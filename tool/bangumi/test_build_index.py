"""Unit tests for tool/bangumi/build_index.py maintenance automation."""

import base64
import gzip
import hashlib
import io
import json
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest import mock
from urllib.error import HTTPError, URLError

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from tool.bangumi import build_index  # noqa: E402


def _make_tarball(items):
    payload = json.dumps({"items": items}).encode("utf-8")
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as archive:
        info = tarfile.TarInfo(name="package/dist/data.json")
        info.size = len(payload)
        archive.addfile(info, io.BytesIO(payload))
    return buf.getvalue()


SAMPLE_ITEMS = [
    {
        "title": "葬送のフリーレン",
        "titleTranslate": {
            "zh-Hans": ["葬送的芙莉莲"],
            "zh-Hant": ["葬送的芙莉蓮"],
            "en": ["Frieren: Beyond Journey's End"],
        },
        "type": "tv",
        "begin": "2026-01-10T14:00:00.000Z",
        "end": "",
        "broadcast": "R/2026-01-10T14:00:00.000Z/P7D",
        "sites": [
            {"site": "bangumi", "id": "400602"},
            {"site": "aniList", "id": "154587"},
            {"site": "bilibili", "id": "21087073"},
        ],
    },
    {
        "title": "Classic Show",
        "titleTranslate": {"zh-Hans": ["经典老番"]},
        "type": "tv",
        "begin": "2021-04-01T15:00:00.000Z",
        "end": "2021-06-24T15:00:00.000Z",
        "broadcast": "R/2021-04-01T15:00:00.000Z/P7D",
        "sites": [
            {"site": "bangumi", "id": "12345"},
            {"site": "iqiyi", "id": "a_19rr9xyz"},
        ],
    },
]


class BuildIndexTests(unittest.TestCase):
    def test_recommended_broadcast_since_rolls_forward_and_caps_future_typos(self):
        self.assertEqual(
            build_index.recommended_broadcast_since(
                SAMPLE_ITEMS, current_since="2025", now_year=2026
            ),
            "2025",
        )
        items_2027 = [
            *SAMPLE_ITEMS,
            {
                **SAMPLE_ITEMS[0],
                "begin": "2027-01-05T14:00:00.000Z",
                "broadcast": "R/2027-01-05T14:00:00.000Z/P7D",
            },
        ]
        self.assertEqual(
            build_index.recommended_broadcast_since(
                items_2027, current_since="2025", now_year=2026
            ),
            "2026",
        )
        # An outlier typo year (2035) must be ignored rather than wiping out current schedules.
        items_typo = [
            *SAMPLE_ITEMS,
            {
                **SAMPLE_ITEMS[0],
                "begin": "2035-01-05T14:00:00.000Z",
                "broadcast": "R/2035-01-05T14:00:00.000Z/P7D",
            },
        ]
        self.assertEqual(
            build_index.recommended_broadcast_since(
                items_typo, current_since="2025", now_year=2026
            ),
            "2025",
        )
        self.assertEqual(
            build_index.recommended_broadcast_since(
                SAMPLE_ITEMS, current_since="2028", now_year=2026
            ),
            "2028",
        )

    def test_build_is_deterministic_sanitizes_fields_and_verifies_digest(self):
        dirty_items = [
            *SAMPLE_ITEMS,
            {
                "title": "Sanitized\tTitle\nLine",
                "titleTranslate": None,
                "type": "tv\nmalicious\tcol",
                "begin": None,
                "end": None,
                "sites": [{"site": "bangumi", "id": "77777"}],
            },
        ]
        blob = _make_tarball(dirty_items)
        digest = hashlib.sha256(blob).hexdigest()
        raw = build_index.build(blob, expected_digest=digest, broadcast_since="2025")
        lines = raw.decode("utf-8").splitlines()
        self.assertEqual(len(lines), 12)
        self.assertEqual(build_index.entry_count(raw), 3)
        # Every column must have identical tab counts (no broken TSV rows).
        self.assertEqual({line.count("\t") for line in lines}, {2})
        self.assertIn(b"400602", raw)
        self.assertIn(b"021087073", raw)
        self.assertIn(b"other", raw)

        with self.assertRaises(ValueError):
            build_index.build(blob, expected_digest="0" * 64, broadcast_since="2025")

    def test_verify_integrity_is_fail_closed_and_supports_multihash_sri(self):
        blob = _make_tarball(SAMPLE_ITEMS)
        sri512 = "sha512-" + base64.b64encode(hashlib.sha512(blob).digest()).decode("ascii")
        sri256 = "sha256-" + base64.b64encode(hashlib.sha256(blob).digest()).decode("ascii")
        build_index.verify_integrity(blob, sri512)
        build_index.verify_integrity(blob, f"sha1-ignored {sri256}")

        with self.assertRaises(ValueError):
            build_index.verify_integrity(blob, "")
        with self.assertRaises(ValueError):
            build_index.verify_integrity(blob + b"x", sri512)
        with self.assertRaises(ValueError):
            build_index.verify_integrity(blob, "md5-invalid")

    def test_fetch_npm_release_validates_semver_tarball_and_integrity(self):
        good_meta = json.dumps(
            {
                "version": "0.3.250",
                "dist": {
                    "tarball": f"{build_index.TARBALL_PREFIX}0.3.250.tgz",
                    "integrity": "sha512-abc",
                },
            }
        ).encode("utf-8")
        with mock.patch.object(build_index, "_http_get", return_value=good_meta):
            res = build_index.fetch_npm_release("latest")
            self.assertEqual(res["version"], "0.3.250")
            self.assertEqual(res["integrity"], "sha512-abc")

        with self.assertRaises(ValueError):
            build_index.fetch_npm_release("../bad")

        bad_tarball = json.dumps(
            {
                "version": "0.3.250",
                "dist": {
                    "tarball": "https://evil.example/bangumi-data-0.3.250.tgz",
                    "integrity": "sha512-abc",
                },
            }
        ).encode("utf-8")
        with mock.patch.object(build_index, "_http_get", return_value=bad_tarball):
            with self.assertRaises(ValueError):
                build_index.fetch_npm_release("latest")

        missing_integrity = json.dumps(
            {
                "version": "0.3.250",
                "dist": {
                    "tarball": f"{build_index.TARBALL_PREFIX}0.3.250.tgz",
                },
            }
        ).encode("utf-8")
        with mock.patch.object(build_index, "_http_get", return_value=missing_integrity):
            with self.assertRaises(ValueError):
                build_index.fetch_npm_release("latest")

    def test_update_pinned_files_against_real_repo_copies_and_rejects_multimatch(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            script = root / "build_index.py"
            title_index = root / "title_index.dart"
            notices = root / "NOTICES"

            script.write_text(build_index.SCRIPT_PATH.read_text(encoding="utf-8"), encoding="utf-8")
            title_index.write_text(
                build_index.TITLE_INDEX_PATH.read_text(encoding="utf-8"), encoding="utf-8"
            )
            notices.write_text(
                build_index.NOTICES_PATH.read_text(encoding="utf-8"), encoding="utf-8"
            )

            new_digest = "b" * 64
            build_index.update_pinned_files(
                new_version="0.3.260",
                new_digest=new_digest,
                new_broadcast_since="2026",
                script_path=script,
                title_index_path=title_index,
                notices_path=notices,
            )

            self.assertIn('VERSION = "0.3.260"', script.read_text(encoding="utf-8"))
            self.assertIn(f'DIGEST = "{new_digest}"', script.read_text(encoding="utf-8"))
            self.assertIn('BROADCAST_SINCE = "2026"', script.read_text(encoding="utf-8"))
            build_index.verify_pinned_metadata(
                "0.3.260", title_index_path=title_index, notices_path=notices
            )

            # Duplicate match must fail atomically without modifying files.
            dup = root / "dup.py"
            dup.write_text(
                'VERSION = "0.3.260"\nVERSION = "0.3.260"\nDIGEST = "'
                + new_digest
                + '"\nBROADCAST_SINCE = "2026"\n',
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                build_index.prepare_pinned_file_updates(
                    new_version="0.3.261",
                    new_digest="c" * 64,
                    new_broadcast_since="2026",
                    script_path=dup,
                    title_index_path=title_index,
                    notices_path=notices,
                )

    def test_anilist_cache_roundtrip_supports_short_titles_and_negative_sentinel(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache_path = Path(tmp) / "anilist_titles.tsv"
            build_index.save_anilist_cache(
                {
                    "153518": "Delicious in Dungeon",
                    "42": "Older\tTitle",
                    "7": "K",
                    "88": "-",
                    "999999": "纯中文不应写入",
                    "bad": "Ignored",
                },
                path=cache_path,
            )
            lines = [
                line
                for line in cache_path.read_text(encoding="utf-8").splitlines()
                if line and not line.startswith("#")
            ]
            self.assertEqual(
                lines,
                [
                    "7\tK",
                    "42\tOlder Title",
                    "88\t-",
                    "153518\tDelicious in Dungeon",
                ],
            )
            loaded = build_index.load_anilist_cache(cache_path)
            self.assertEqual(
                loaded,
                {
                    "7": "K",
                    "42": "Older Title",
                    "88": "-",
                    "153518": "Delicious in Dungeon",
                },
            )

    def test_select_anilist_fetch_ids_matches_records_and_prioritizes_uncached(self):
        items = [
            *SAMPLE_ITEMS,
            {
                "title": "ダンジョン飯",
                "titleTranslate": {"zh-Hans": ["迷宫饭"]},
                "type": "tv",
                "begin": "2024-01-04T13:30:00.000Z",
                "end": "",
                "sites": [
                    {"site": "bangumi", "id": "395491"},
                    {"site": "aniList", "id": "153518"},
                ],
            },
            {
                "title": "新作アニメ",
                "titleTranslate": {"zh-Hans": ["今年新番"]},
                "type": "tv",
                "begin": "2026-10-05T13:30:00.000Z",
                "end": "",
                "sites": [
                    {"site": "bangumi", "id": "500001"},
                    {"site": "aniList", "id": "190001"},
                ],
            },
            # Already clean Latin native title -> skipped!
            {
                "title": "PLUTO",
                "titleTranslate": {"zh-Hans": ["冥王"]},
                "type": "web",
                "begin": "2023-10-26T00:00:00.000Z",
                "end": "",
                "sites": [
                    {"site": "bangumi", "id": "419222"},
                    {"site": "aniList", "id": "99088"},
                ],
            },
            # Missing bangumi ID -> skipped (records() drops it too)!
            {
                "title": "無番組ID作品",
                "titleTranslate": {"zh-Hans": ["无Bangumi条目"]},
                "type": "tv",
                "begin": "2026-07-01T00:00:00.000Z",
                "end": "",
                "sites": [{"site": "aniList", "id": "222222"}],
            },
        ]
        # Uncached 153518 (2024) comes BEFORE already-cached recent refresh 190001 (2026).
        selected = build_index.select_anilist_fetch_ids(
            items,
            cache={"190001": "Shinsaku Anime"},
            refresh_since_year=2025,
        )
        self.assertEqual(selected, ["153518", "190001"])

    def test_fetch_anilist_titles_handles_graphql_null_page_5xx_429_and_budget(self):
        # 1. GraphQL HTTP 200 with Page: null + errors must soft-degrade, never AttributeError.
        res_null, attempted_null, warn_null = build_index.fetch_anilist_titles(
            ["153518"],
            sleep_seconds=0,
            max_retries=0,
            fetcher=lambda _: {"data": {"Page": None}, "errors": [{"status": 500, "message": "Internal"}]},
            sleeper=lambda _: None,
        )
        self.assertEqual(res_null, {})
        self.assertEqual(attempted_null, 0)
        self.assertIn("Internal", warn_null)

        # 2. HTTP 502 retries cleanly and negative-caches absent IDs in valid batches.
        calls = []

        def flaky_502(batch):
            calls.append(list(batch))
            if len(calls) == 1:
                raise HTTPError(build_index.ANILIST_GRAPHQL_URL, 502, "Bad Gateway", hdrs={}, fp=None)
            return {
                "data": {
                    "Page": {
                        "media": [
                            {
                                "id": 153518,
                                "title": {"english": "Delicious in Dungeon", "romaji": "Dungeon Meshi"},
                            }
                        ]
                    }
                }
            }

        res_502, att_502, warn_502 = build_index.fetch_anilist_titles(
            ["153518", "999999"],
            batch_size=2,
            sleep_seconds=0,
            max_retries=1,
            fetcher=flaky_502,
            sleeper=lambda _: None,
        )
        self.assertEqual(warn_502, "")
        self.assertEqual(att_502, 2)
        self.assertEqual(res_502, {"153518": "Delicious in Dungeon", "999999": "-"})

        # 3. Retry-After header clamping + 429 soft-degrade preserves prior batch.
        slept = []
        batch_idx = 0

        def rate_limited(batch):
            nonlocal batch_idx
            batch_idx += 1
            if batch_idx == 1:
                return (
                    {
                        "data": {
                            "Page": {
                                "media": [
                                    {"id": 153518, "title": {"english": None, "romaji": "Dungeon Meshi"}}
                                ]
                            }
                        }
                    },
                    "0",
                    None,
                )
            raise HTTPError(
                build_index.ANILIST_GRAPHQL_URL,
                429,
                "Too Many Requests",
                hdrs={"Retry-After": "999"},
                fp=None,
            )

        res_429, att_429, warn_429 = build_index.fetch_anilist_titles(
            ["153518", "190001"],
            batch_size=1,
            sleep_seconds=0,
            max_retries=1,
            fetcher=rate_limited,
            sleeper=slept.append,
        )
        self.assertEqual(res_429, {"153518": "Dungeon Meshi"})
        self.assertEqual(att_429, 1)
        self.assertIn("HTTP 429", warn_429)
        self.assertIn(65.0, slept)  # Clamped from 999 -> 65.0

        # 4. URLError soft-degrades cleanly.
        res_net, _, warn_net = build_index.fetch_anilist_titles(
            ["153518"],
            sleep_seconds=0,
            max_retries=0,
            fetcher=lambda _: (_ for _ in ()).throw(URLError("offline")),
            sleeper=lambda _: None,
        )
        self.assertEqual(res_net, {})
        self.assertIn("URLError", warn_net)

        # 5. Wall-clock budget stops before timeout.
        now = [0.0]

        def fake_clock():
            val = now[0]
            now[0] += 10.0
            return val

        res_budget, att_budget, warn_budget = build_index.fetch_anilist_titles(
            ["153518", "190001"],
            batch_size=1,
            sleep_seconds=0,
            max_seconds=5.0,
            fetcher=lambda _: {"data": {"Page": {"media": []}}},
            sleeper=lambda _: None,
            clock=fake_clock,
        )
        self.assertEqual(res_budget, {})
        self.assertEqual(att_budget, 0)
        self.assertIn("budget", warn_budget)

        # 6. Invalid batch_size / negative max_batches raise ValueError.
        with self.assertRaises(ValueError):
            build_index.fetch_anilist_titles(["1"], batch_size=51)
        with self.assertRaises(ValueError):
            build_index.fetch_anilist_titles(["1"], max_batches=-1)

    def test_build_merges_anilist_titles_ignores_sentinel_and_preserves_bangumi_en(self):
        items = [
            *SAMPLE_ITEMS,
            {
                "title": "ダンジョン飯",
                "titleTranslate": {"zh-Hans": ["迷宫饭"]},
                "type": "tv",
                "begin": "2024-01-04T13:30:00.000Z",
                "end": "",
                "sites": [
                    {"site": "bangumi", "id": "395491"},
                    {"site": "aniList", "id": "153518"},
                ],
            },
            {
                "title": "未命名作品",
                "titleTranslate": {"zh-Hans": ["无英文名番"]},
                "type": "tv",
                "begin": "2024-04-01T13:30:00.000Z",
                "end": "",
                "sites": [
                    {"site": "bangumi", "id": "399999"},
                    {"site": "aniList", "id": "166666"},
                ],
            },
        ]
        blob = _make_tarball(items)
        digest = hashlib.sha256(blob).hexdigest()
        raw_plain = build_index.build(blob, expected_digest=digest, broadcast_since="2025")
        raw_enriched = build_index.build(
            blob,
            expected_digest=digest,
            broadcast_since="2025",
            anilist_titles={
                "154587": "Should Not Overwrite",
                "153518": "Delicious in Dungeon",
                "166666": "-",
            },
        )
        self.assertEqual(len(raw_enriched.decode("utf-8").splitlines()), 12)
        # Classic Show already has Latin native title -> counts in both plain (2) & enriched (3).
        self.assertEqual(build_index.english_title_count(raw_plain), 2)
        self.assertEqual(build_index.english_title_count(raw_enriched), 3)
        self.assertIn(b"Frieren: Beyond Journey's End", raw_enriched)
        self.assertNotIn(b"Should Not Overwrite", raw_enriched)
        self.assertIn(b"Delicious in Dungeon", raw_enriched)
        # Negative sentinel '-' must never leak into column 10.
        self.assertNotIn("-", raw_enriched.decode("utf-8").splitlines()[10].split("\t"))

    def test_cli_end_to_end_update_and_verify_with_shrink_guard(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            script = root / "build_index.py"
            title_index = root / "title_index.dart"
            notices = root / "NOTICES"
            output = root / "bangumi.tsv.gz"
            cache = root / "anilist_titles.tsv"
            archive = root / "bangumi-data.tgz"
            summary = root / "summary.md"

            script.write_text(build_index.SCRIPT_PATH.read_text(encoding="utf-8"), encoding="utf-8")
            title_index.write_text(
                build_index.TITLE_INDEX_PATH.read_text(encoding="utf-8"), encoding="utf-8"
            )
            notices.write_text(
                build_index.NOTICES_PATH.read_text(encoding="utf-8"), encoding="utf-8"
            )
            archive.write_bytes(_make_tarball(SAMPLE_ITEMS))

            with (
                mock.patch.object(build_index, "SCRIPT_PATH", script),
                mock.patch.object(build_index, "TITLE_INDEX_PATH", title_index),
                mock.patch.object(build_index, "NOTICES_PATH", notices),
                mock.patch.object(build_index, "OUTPUT", output),
                mock.patch.object(build_index, "ANILIST_CACHE_PATH", cache),
            ):
                build_index.main(
                    [
                        "--update",
                        "--archive",
                        str(archive),
                        "--version",
                        "0.3.255",
                        "--summary-file",
                        str(summary),
                    ]
                )
                self.assertTrue(output.exists())
                self.assertIn("0.3.255", summary.read_text(encoding="utf-8"))

                # Verify updated snapshot with updated module constants.
                new_digest = hashlib.sha256(archive.read_bytes()).hexdigest()
                with (
                    mock.patch.object(build_index, "VERSION", "0.3.255"),
                    mock.patch.object(build_index, "DIGEST", new_digest),
                ):
                    build_index.main(["--verify", "--archive", str(archive)])

                # Shrink guard blocks sudden >20% drop unless --allow-shrink is passed.
                smaller = root / "small.tgz"
                smaller.write_bytes(_make_tarball([SAMPLE_ITEMS[0]]))
                with self.assertRaises(SystemExit):
                    build_index.main(
                        ["--update", "--archive", str(smaller), "--version", "0.3.256"]
                    )

    def test_checked_in_snapshot_and_metadata_are_valid(self):
        raw = gzip.decompress(build_index.OUTPUT.read_bytes())
        self.assertGreater(build_index.entry_count(raw), 5000)
        build_index.verify_pinned_metadata(build_index.VERSION)


if __name__ == "__main__":
    unittest.main()
