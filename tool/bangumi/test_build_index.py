"""Unit tests for tool/bangumi/build_index.py maintenance automation."""

import base64
import gzip
import hashlib
import io
import json
import tarfile
import tempfile
import unittest
from pathlib import Path

from tool.bangumi import build_index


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
    def test_recommended_broadcast_since_rolls_forward_without_regressing(self):
        self.assertEqual(
            build_index.recommended_broadcast_since(SAMPLE_ITEMS, current_since="2025"),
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
            build_index.recommended_broadcast_since(items_2027, current_since="2025"),
            "2026",
        )
        self.assertEqual(
            build_index.recommended_broadcast_since(SAMPLE_ITEMS, current_since="2028"),
            "2028",
        )

    def test_build_is_deterministic_and_verifies_digest(self):
        blob = _make_tarball(SAMPLE_ITEMS)
        digest = hashlib.sha256(blob).hexdigest()
        raw = build_index.build(blob, expected_digest=digest, broadcast_since="2025")
        self.assertEqual(build_index.entry_count(raw), 2)
        self.assertIn(b"400602", raw)
        self.assertIn(b"021087073", raw)

        with self.assertRaises(ValueError):
            build_index.build(blob, expected_digest="0" * 64, broadcast_since="2025")

    def test_verify_integrity_accepts_valid_sha512_and_rejects_mismatch(self):
        blob = _make_tarball(SAMPLE_ITEMS)
        sri = "sha512-" + base64.b64encode(hashlib.sha512(blob).digest()).decode("ascii")
        build_index.verify_integrity(blob, sri)

        with self.assertRaises(ValueError):
            build_index.verify_integrity(blob + b"x", sri)

        with self.assertRaises(ValueError):
            build_index.verify_integrity(blob, "md5-invalid")

    def test_update_pinned_files_keeps_all_three_locations_in_sync(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            script = root / "build_index.py"
            title_index = root / "title_index.dart"
            notices = root / "NOTICES"

            script.write_text(
                'VERSION = "0.3.242"\n'
                'DIGEST = "' + ("a" * 64) + '"\n'
                'BROADCAST_SINCE = "2025"\n',
                encoding="utf-8",
            )
            title_index.write_text(
                "class TitleIndex {\n"
                "  static const version = '0.3.242';\n"
                "}\n",
                encoding="utf-8",
            )
            notices.write_text(
                "Source: bangumi-data 0.3.242, by the bangumi-data contributors\n"
                "https://github.com/bangumi-data/bangumi-data\n"
                "https://www.npmjs.com/package/bangumi-data/v/0.3.242\n",
                encoding="utf-8",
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
            self.assertIn("static const version = '0.3.260';", title_index.read_text(encoding="utf-8"))
            notices_out = notices.read_text(encoding="utf-8")
            self.assertIn("Source: bangumi-data 0.3.260, by the bangumi-data contributors", notices_out)
            self.assertIn("https://www.npmjs.com/package/bangumi-data/v/0.3.260", notices_out)

    def test_aod_english_enrichment_fills_missing_english_without_overwriting(self):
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
                    {"site": "mal", "id": "52701"},
                ],
            },
        ]
        aod_payload = json.dumps(
            {
                "data": [
                    {
                        "title": "Sousou no Frieren",
                        "sources": ["https://anilist.co/anime/154587"],
                    },
                    {
                        "title": "Dungeon Meshi",
                        "sources": [
                            "https://anilist.co/anime/153518",
                            "https://myanimelist.net/anime/52701",
                        ],
                    },
                    {
                        "title": "纯中文标题不应混入",
                        "sources": ["https://anilist.co/anime/999999"],
                    },
                ]
            }
        ).encode("utf-8")
        aod_titles = build_index.extract_aod_english(aod_payload)
        self.assertEqual(aod_titles["aniList"]["153518"], "Dungeon Meshi")
        self.assertNotIn("999999", aod_titles["aniList"])

        blob = _make_tarball(items)
        digest = hashlib.sha256(blob).hexdigest()
        raw_plain = build_index.build(blob, expected_digest=digest, broadcast_since="2025")
        raw_enriched = build_index.build(
            blob,
            expected_digest=digest,
            broadcast_since="2025",
            aod_titles=aod_titles,
        )
        self.assertEqual(len(raw_enriched.decode("utf-8").splitlines()), 12)
        self.assertEqual(build_index.english_title_count(raw_plain), 1)
        self.assertEqual(build_index.english_title_count(raw_enriched), 2)
        # Preserves existing bangumi-data English title for Frieren.
        self.assertIn(b"Frieren: Beyond Journey's End", raw_enriched)
        # Fills missing English/Romaji title for Dungeon Meshi.
        self.assertIn(b"Dungeon Meshi", raw_enriched)

    def test_checked_in_snapshot_is_valid_gzip(self):
        raw = gzip.decompress(build_index.OUTPUT.read_bytes())
        self.assertGreater(build_index.entry_count(raw), 5000)


if __name__ == "__main__":
    unittest.main()
