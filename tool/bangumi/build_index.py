"""Build and maintain the optional local catalogue from the pinned CC BY 4.0 bangumi-data snapshot.

Only the data file is read from the npm archive. No installation, extraction of
paths or evaluation of package code is necessary.

Optionally enriches missing English/Romaji titles directly from AniList's
official public GraphQL API into the checked-in incremental cache
(`tool/bangumi/anilist_titles.tsv`), avoiding archived or ODbL-licensed
third-party aggregator datasets while keeping `--verify` 100% offline and
deterministic.
"""

import argparse
import base64
import csv
import gzip
import hashlib
import io
import json
import re
import shutil
import subprocess
import tarfile
import tempfile
import time
from collections import Counter
from datetime import UTC, datetime
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

VERSION = "0.3.242"
URL = f"https://registry.npmjs.org/bangumi-data/-/bangumi-data-{VERSION}.tgz"
DIGEST = "461917815274df54396c294fbf455cf32825b8ed0b1976cba8f276be2d31a61a"
BROADCAST_SINCE = "2025"

ROOT = Path(__file__).resolve().parents[2]
SCRIPT_PATH = Path(__file__).resolve()
TITLE_INDEX_PATH = ROOT / "lib/data/title_index.dart"
NOTICES_PATH = ROOT / "NOTICES"
OUTPUT = ROOT / "assets/catalog/bangumi.tsv.gz"
ANILIST_CACHE_PATH = SCRIPT_PATH.with_name("anilist_titles.tsv")
ANILIST_CACHE_HEADER = (
    "# Incremental AniList English/Romaji title cache for bangumi-data entries.\n"
    "# Format: <aniListId>\\t<english_or_romaji_title> (sorted numerically by ID).\n"
)

PLATFORMS = ("bilibili", "acfun", "youku", "qq", "iqiyi", "mgtv")
SEMVER_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
TARBALL_PREFIX = "https://registry.npmjs.org/bangumi-data/-/bangumi-data-"
ANILIST_GRAPHQL_URL = "https://graphql.anilist.co"
MAX_TARBALL_BYTES = 16 << 20
USER_AGENT = "shiori-bangumi-index-builder/1.0"
_LATIN_RE = re.compile(r"[A-Za-z]{2,}")
_CJK_RE = re.compile(r"[\u3040-\u30ff\u3400-\u9fff]")
_ANILIST_QUERY = """
query ($ids: [Int], $perPage: Int) {
  Page(page: 1, perPage: $perPage) {
    media(id_in: $ids, type: ANIME) {
      id
      title {
        english
        romaji
      }
    }
  }
}
""".strip()


def number(value):
    text = str(value or "")
    return text if re.fullmatch(r"[1-9][0-9]{0,8}", text) else ""


def identifiers(record, site):
    return {
        number(x.get("id")) for x in record["sites"] if x["site"] == site and number(x.get("id"))
    }


def minute(iso):
    if not iso:
        return 0
    return int(datetime.fromisoformat(iso).timestamp() // 60)


def recommended_broadcast_since(items, current_since=BROADCAST_SINCE):
    """Keep a rolling 2-year window of weekly schedules without moving backward."""
    years = [
        int(item["begin"][:4])
        for item in items
        if item.get("broadcast")
        and re.fullmatch(r"[0-9]{4}", (item.get("begin") or "")[:4])
    ]
    if not years:
        return current_since
    target = max(years) - 1
    current = int(current_since) if re.fullmatch(r"[0-9]{4}", current_since) else 2025
    return str(max(current, target))


def clean_latin_title(value):
    """Return a clean single-line Latin/English title or empty string."""
    cleaned = " ".join(str(value or "").split()).replace("\t", " ")
    if not cleaned or not _LATIN_RE.search(cleaned) or _CJK_RE.search(cleaned):
        return ""
    return cleaned


def load_anilist_cache(path=ANILIST_CACHE_PATH):
    """Load the checked-in incremental AniList ID -> English/Romaji title cache."""
    if not path.exists():
        return {}
    mapping = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t", 1)
        if len(parts) != 2:
            continue
        al_id = number(parts[0].strip())
        title = clean_latin_title(parts[1])
        if al_id and title:
            mapping[al_id] = title
    return mapping


def save_anilist_cache(mapping, path=ANILIST_CACHE_PATH):
    """Write the AniList title cache sorted numerically by ID for minimal git diffs."""
    clean = {}
    for raw_id, raw_title in mapping.items():
        al_id = number(raw_id)
        title = clean_latin_title(raw_title)
        if al_id and title:
            clean[al_id] = title
    lines = [
        f"{al_id}\t{clean[al_id]}\n"
        for al_id in sorted(clean, key=int)
    ]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(ANILIST_CACHE_HEADER + "".join(lines), encoding="utf-8")


def select_anilist_fetch_ids(items, cache, *, refresh_since_year=None):
    """Select unique AniList IDs needing English/Romaji titles, newest seasons first.

    Includes:
    1. Entries whose bangumi-data `en` title is empty and ID is not yet in `cache`.
    2. Entries whose premiere year >= `refresh_since_year` (rolling refresh so
       late-announced official English titles replace early romaji).
    """
    counts = Counter(i for item in items for i in identifiers(item, "aniList"))
    candidates = []
    seen = set()
    for item in items:
        translations = item.get("titleTranslate", {})
        existing_en = " ".join((translations.get("en") or [""])[0].split())
        if existing_en:
            continue
        ids = identifiers(item, "aniList")
        if len(ids) != 1:
            continue
        al_id = next(iter(ids))
        if counts[al_id] != 1 or al_id in seen:
            continue
        begin = str(item.get("begin") or "")
        year = int(begin[:4]) if re.fullmatch(r"[0-9]{4}", begin[:4]) else 0
        needs_refresh = refresh_since_year is not None and year >= refresh_since_year
        if al_id in cache and not needs_refresh:
            continue
        seen.add(al_id)
        candidates.append((begin[:10], int(al_id), al_id))
    # Prioritize newest anime first so partial/rate-limited runs cover recent seasons first.
    candidates.sort(key=lambda row: (row[0], row[1]), reverse=True)
    return [row[2] for row in candidates]


def _post_anilist_batch(batch_ids):
    body = json.dumps(
        {
            "query": _ANILIST_QUERY,
            "variables": {"ids": [int(i) for i in batch_ids], "perPage": len(batch_ids)},
        }
    ).encode("utf-8")
    req = Request(
        ANILIST_GRAPHQL_URL,
        data=body,
        headers={
            "Content-Type": "application/json",
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        },
        method="POST",
    )
    with urlopen(req, timeout=30) as response:
        data = response.read(2 << 20)
    return json.loads(data.decode("utf-8"))


def fetch_anilist_titles(
    ids,
    *,
    batch_size=50,
    max_batches=None,
    sleep_seconds=2.2,
    max_retries=2,
    fetcher=None,
    sleeper=time.sleep,
):
    """Fetch official English (fallback Romaji) titles from AniList in batches.

    Soft-degrades on HTTP 429 / Cloudflare / transient network failures by
    returning all batches collected so far plus a human-readable warning string,
    so a temporary AniList outage never blocks bangumi-data updates.
    """
    call = fetcher or _post_anilist_batch
    resolved = {}
    warning = ""
    batches = [ids[i : i + batch_size] for i in range(0, len(ids), batch_size)]
    if max_batches is not None and max_batches >= 0:
        batches = batches[:max_batches]

    for idx, batch in enumerate(batches):
        if idx > 0 and sleep_seconds > 0:
            sleeper(sleep_seconds)
        payload = None
        for attempt in range(max_retries + 1):
            try:
                payload = call(batch)
                break
            except HTTPError as err:
                if err.code == 429 and attempt < max_retries:
                    raw_wait = err.headers.get("Retry-After") if err.headers else None
                    try:
                        wait = min(max(float(raw_wait), 2.0), 65.0) if raw_wait else 15.0 * (attempt + 1)
                    except ValueError:
                        wait = 15.0 * (attempt + 1)
                    sleeper(wait)
                    continue
                warning = f"AniList HTTP {err.code} after {idx}/{len(batches)} batches (kept existing + partial cache)"
                return resolved, warning
            except (URLError, TimeoutError, OSError, ValueError, json.JSONDecodeError) as err:
                if attempt < max_retries:
                    sleeper(3.0 * (attempt + 1))
                    continue
                warning = f"AniList request failed ({type(err).__name__}) after {idx}/{len(batches)} batches"
                return resolved, warning

        media_list = ((payload or {}).get("data") or {}).get("Page", {}).get("media")
        if not isinstance(media_list, list):
            warning = f"Unexpected AniList payload at batch {idx + 1}/{len(batches)}"
            return resolved, warning
        for media in media_list:
            if not isinstance(media, dict):
                continue
            al_id = number(media.get("id"))
            title_obj = media.get("title") or {}
            chosen = clean_latin_title(title_obj.get("english")) or clean_latin_title(
                title_obj.get("romaji")
            )
            if al_id and chosen:
                resolved[al_id] = chosen

    return resolved, warning


def records(items, broadcast_since=BROADCAST_SINCE, anilist_titles=None):
    """An ID shared by several seasons is never evidence for an automatic match."""
    counts = {
        site: Counter(i for item in items for i in identifiers(item, site))
        for site in ("bangumi", "mal", "aniList")
    }
    en_by_al = anilist_titles or {}

    def unique(item, key):
        values = identifiers(item, key)
        if len(values) != 1:
            return ""
        value = next(iter(values))
        return value if counts[key][value] == 1 else ""

    for item in items:
        bgm = unique(item, "bangumi")
        translations = item.get("titleTranslate", {})
        title = " ".join((translations.get("zh-Hans") or [item["title"]])[0].split())
        if not bgm or not title:
            continue
        al_id = unique(item, "aniList")
        mal_id = unique(item, "mal")
        en_title = (translations.get("en") or [""])[0]
        if not " ".join(en_title.split()) and al_id:
            en_title = en_by_al.get(al_id, "")
        # Keep a single native spelling and the first credited translations.
        # Never infer a title or transliteration from a different season.
        names = {title}
        variants = []
        for text in (
            item["title"],
            en_title,
            (translations.get("zh-Hant") or [""])[0],
        ):
            name = " ".join(text.split())
            variants.append("" if name in names else name)
            names.add(name)
        sites = []
        for listing in item["sites"]:
            site = listing["site"]
            code = listing.get("id", "")
            if site in PLATFORMS and re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", code):
                sites.append(f"{PLATFORMS.index(site)}{code}")
        # Retain weekly broadcast timing where it can still help during an
        # outage. The compact index deliberately contains no episode guesses.
        first = end = 0
        match = re.fullmatch(r"R/([^/]+)/P7D", item.get("broadcast", ""))
        if match and item["begin"][:4] >= broadcast_since:
            first = minute(match.group(1))
            end = minute(item["end"])
        date = item["begin"][:10].replace("-", "")
        if item["begin"]:
            start = datetime.fromtimestamp(minute(item["begin"]) * 60 + 9 * 3600, UTC)
            date = start.strftime("%Y%m%d")
        yield (
            bgm,
            al_id,
            mal_id,
            date,
            item["type"],
            first or "",
            end or "",
            ",".join(sites),
            title,
            *variants,
        )


def extract_items(blob):
    with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as archive:
        member = archive.extractfile("package/dist/data.json")
        if member is None:
            raise ValueError("Missing package/dist/data.json in bangumi-data archive")
        source = json.load(member)
    return source["items"]


def build(blob, expected_digest=DIGEST, broadcast_since=BROADCAST_SINCE, anilist_titles=None):
    if expected_digest is not None and hashlib.sha256(blob).hexdigest() != expected_digest:
        raise ValueError("Unexpected bangumi-data package digest")
    items = extract_items(blob)
    buf = io.StringIO()
    writer = csv.writer(
        buf, delimiter="\t", quoting=csv.QUOTE_NONE, quotechar=None, lineterminator="\n"
    )
    # Group like fields so gzip can reuse matches across many more titles.
    writer.writerows(
        zip(
            *records(
                items,
                broadcast_since=broadcast_since,
                anilist_titles=anilist_titles,
            ),
            strict=True,
        )
    )
    return buf.getvalue().encode("utf-8")


def entry_count(raw):
    if not raw:
        return 0
    return raw.partition(b"\n")[0].count(b"\t") + 1


def english_title_count(raw):
    if not raw:
        return 0
    lines = raw.decode("utf-8").splitlines()
    if len(lines) <= 10:
        return 0
    return sum(1 for cell in lines[10].split("\t") if cell)


def compact(raw):
    """Emit standard gzip so every platform can use its existing decoder."""
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "bangumi.tsv"
        source.write_bytes(raw)
        data = subprocess.check_output(["zopfli", "--gzip", "--i80", "-c", str(source)])
    if gzip.decompress(data) != raw:
        raise ValueError("Catalogue changed during compression")
    return data


def _http_get(url, max_bytes=MAX_TARBALL_BYTES):
    req = Request(url, headers={"User-Agent": USER_AGENT})
    with urlopen(req, timeout=40) as response:
        data = response.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise ValueError(f"Response from {url} exceeded {max_bytes} bytes")
    return data


def fetch_npm_release(version="latest"):
    """Fetch and validate bangumi-data release metadata from the npm registry."""
    target = version.strip() or "latest"
    if target != "latest" and not SEMVER_RE.fullmatch(target):
        raise ValueError(f"Invalid bangumi-data version: {target!r}")
    meta_url = f"https://registry.npmjs.org/bangumi-data/{quote(target, safe='')}"
    meta = json.loads(_http_get(meta_url, max_bytes=2 << 20).decode("utf-8"))
    resolved = str(meta.get("version") or "")
    if not SEMVER_RE.fullmatch(resolved):
        raise ValueError(f"Unexpected upstream version: {resolved!r}")
    dist = meta.get("dist") or {}
    tarball = str(dist.get("tarball") or "")
    expected_tarball = f"{TARBALL_PREFIX}{resolved}.tgz"
    if tarball != expected_tarball:
        raise ValueError(
            f"Unexpected tarball URL {tarball!r} (expected {expected_tarball!r})"
        )
    return {
        "version": resolved,
        "tarball": tarball,
        "integrity": str(dist.get("integrity") or ""),
    }


def verify_integrity(blob, integrity):
    """Verify npm Subresource Integrity (e.g. sha512-...) when provided."""
    if not integrity:
        return
    algo, sep, encoded = integrity.partition("-")
    if sep != "-" or algo not in ("sha512", "sha256"):
        raise ValueError(f"Unsupported integrity format: {integrity!r}")
    actual = base64.b64encode(hashlib.new(algo, blob).digest()).decode("ascii")
    if actual != encoded:
        raise ValueError(f"npm {algo} integrity mismatch")


def _replace_once(text, pattern, replacement, label):
    updated, count = re.subn(pattern, replacement, text, count=1, flags=re.MULTILINE)
    if count != 1:
        raise ValueError(f"Could not update {label}")
    return updated


def update_pinned_files(
    *,
    new_version,
    new_digest,
    new_broadcast_since,
    script_path=SCRIPT_PATH,
    title_index_path=TITLE_INDEX_PATH,
    notices_path=NOTICES_PATH,
):
    """Synchronize pinned snapshot version, digest, and attribution across repo files."""
    script_text = script_path.read_text(encoding="utf-8")
    script_text = _replace_once(
        script_text,
        r'^VERSION = "[^"]+"$',
        f'VERSION = "{new_version}"',
        "VERSION in build_index.py",
    )
    script_text = _replace_once(
        script_text,
        r'^DIGEST = "[0-9a-f]{64}"$',
        f'DIGEST = "{new_digest}"',
        "DIGEST in build_index.py",
    )
    script_text = _replace_once(
        script_text,
        r'^BROADCAST_SINCE = "[0-9]{4}"$',
        f'BROADCAST_SINCE = "{new_broadcast_since}"',
        "BROADCAST_SINCE in build_index.py",
    )

    title_text = title_index_path.read_text(encoding="utf-8")
    title_text = _replace_once(
        title_text,
        r"^(\s*static const version = ')[^']+(';)$",
        rf"\g<1>{new_version}\g<2>",
        "TitleIndex.version in title_index.dart",
    )

    notices_text = notices_path.read_text(encoding="utf-8")
    notices_text = _replace_once(
        notices_text,
        r"^(Source: bangumi-data )[0-9]+\.[0-9]+\.[0-9]+(, by the bangumi-data contributors)$",
        rf"\g<1>{new_version}\g<2>",
        "Source version in NOTICES",
    )
    notices_text = _replace_once(
        notices_text,
        r"^(https://www\.npmjs\.com/package/bangumi-data/v/)[0-9]+\.[0-9]+\.[0-9]+$",
        rf"\g<1>{new_version}",
        "npm URL in NOTICES",
    )

    script_path.write_text(script_text, encoding="utf-8")
    title_index_path.write_text(title_text, encoding="utf-8")
    notices_path.write_text(notices_text, encoding="utf-8")


def _existing_stats(output_path=OUTPUT):
    if not output_path.exists():
        return 0, 0, 0
    compressed = output_path.read_bytes()
    raw = gzip.decompress(compressed)
    return entry_count(raw), english_title_count(raw), len(compressed)


def _format_summary(
    *,
    old_version,
    new_version,
    old_entries,
    new_entries,
    old_english,
    new_english,
    old_bytes,
    new_bytes,
    digest,
    broadcast_since,
    anilist_queried=0,
    anilist_updated=0,
    anilist_cache_size=0,
    anilist_warning="",
):
    entry_delta = new_entries - old_entries
    english_delta = new_english - old_english
    byte_delta = new_bytes - old_bytes
    sign_e = "+" if entry_delta >= 0 else ""
    sign_en = "+" if english_delta >= 0 else ""
    sign_b = "+" if byte_delta >= 0 else ""
    old_pct = (old_english / old_entries * 100.0) if old_entries else 0.0
    new_pct = (new_english / new_entries * 100.0) if new_entries else 0.0
    lines = [
        f"### bangumi-data snapshot update (`{old_version}` -> `{new_version}`)\n",
        "| Metric | Before | After | Delta |",
        "| --- | ---: | ---: | ---: |",
        f"| Upstream version | `{old_version}` | `{new_version}` | - |",
        f"| Indexed titles | {old_entries} | {new_entries} | {sign_e}{entry_delta} |",
        f"| English/Romaji titles | {old_english} ({old_pct:.1f}%) | {new_english} ({new_pct:.1f}%) | {sign_en}{english_delta} |",
        f"| Compressed size (`bangumi.tsv.gz`) | {old_bytes:,} B | {new_bytes:,} B | {sign_b}{byte_delta:,} B |",
        f"| Broadcast schedule cutoff | `{BROADCAST_SINCE}` | `{broadcast_since}` | - |\n",
        f"- Tarball SHA-256: `{digest}`",
        f"- Upstream package: https://www.npmjs.com/package/bangumi-data/v/{new_version}",
        "- License: CC BY 4.0 (`NOTICES` updated automatically)",
        f"- AniList incremental title cache (`tool/bangumi/anilist_titles.tsv`): {anilist_cache_size} entries (queried {anilist_queried}, updated {anilist_updated})",
    ]
    if anilist_warning:
        lines.append(f"- AniList sync note (soft-degraded): {anilist_warning}")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    parser.add_argument(
        "--version",
        default="latest",
        help="Target bangumi-data npm version for --check or --update (default: latest)",
    )
    parser.add_argument(
        "--zopfli",
        action="store_true",
        help="Recreate the compact checked-in gzip with Zopfli (if installed)",
    )
    parser.add_argument(
        "--sync-anilist",
        action="store_true",
        help="Incrementally fetch missing/current-year English/Romaji titles from AniList GraphQL into anilist_titles.tsv",
    )
    parser.add_argument(
        "--anilist-max-batches",
        type=int,
        default=None,
        help="Optional cap on AniList GraphQL batches (50 IDs/batch) per run",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit machine-readable JSON output for --check",
    )
    parser.add_argument(
        "--summary-file",
        type=Path,
        help="Optional path to write a Markdown update summary for CI PRs",
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify", action="store_true")
    mode.add_argument(
        "--check",
        action="store_true",
        help="Check whether a newer bangumi-data release exists on npm",
    )
    mode.add_argument(
        "--update",
        action="store_true",
        help="Fetch the target bangumi-data release, update pinned metadata, and rebuild bangumi.tsv.gz",
    )
    args = parser.parse_args()

    if args.check:
        release = fetch_npm_release(args.version)
        outdated = release["version"] != VERSION
        payload = {
            "current": VERSION,
            "latest": release["version"],
            "outdated": outdated,
            "tarball": release["tarball"],
        }
        if args.json:
            print(json.dumps(payload))
        else:
            status = "update available" if outdated else "up to date"
            print(f"bangumi-data {VERSION} -> {release['version']} ({status})")
        return

    if args.update:
        old_entries, old_english, old_bytes = _existing_stats(OUTPUT)
        if args.archive:
            if not SEMVER_RE.fullmatch(args.version):
                raise SystemExit("--archive with --update requires an explicit --version x.y.z")
            new_version = args.version
            blob = args.archive.read_bytes()
        else:
            release = fetch_npm_release(args.version)
            new_version = release["version"]
            blob = _http_get(release["tarball"])
            verify_integrity(blob, release["integrity"])
        new_digest = hashlib.sha256(blob).hexdigest()
        items = extract_items(blob)
        new_broadcast_since = recommended_broadcast_since(items, BROADCAST_SINCE)

        anilist_cache = load_anilist_cache(ANILIST_CACHE_PATH)
        anilist_queried = 0
        anilist_updated = 0
        anilist_warning = ""
        if args.sync_anilist:
            refresh_year = datetime.now(UTC).year
            fetch_ids = select_anilist_fetch_ids(
                items,
                anilist_cache,
                refresh_since_year=refresh_year,
            )
            anilist_queried = len(fetch_ids)
            if fetch_ids:
                fetched, anilist_warning = fetch_anilist_titles(
                    fetch_ids,
                    max_batches=args.anilist_max_batches,
                )
                for aid, title in fetched.items():
                    if anilist_cache.get(aid) != title:
                        anilist_cache[aid] = title
                        anilist_updated += 1
                if anilist_updated > 0 or not ANILIST_CACHE_PATH.exists():
                    save_anilist_cache(anilist_cache, ANILIST_CACHE_PATH)

        raw = build(
            blob,
            expected_digest=new_digest,
            broadcast_since=new_broadcast_since,
            anilist_titles=anilist_cache,
        )
        OUTPUT.parent.mkdir(exist_ok=True, parents=True)
        use_zopfli = args.zopfli and shutil.which("zopfli") is not None
        if args.zopfli and not use_zopfli:
            raise SystemExit("--zopfli requested, but 'zopfli' binary is not on PATH")
        data = compact(raw) if use_zopfli else gzip.compress(raw, compresslevel=9, mtime=0)
        OUTPUT.write_bytes(data)
        update_pinned_files(
            new_version=new_version,
            new_digest=new_digest,
            new_broadcast_since=new_broadcast_since,
        )
        new_entries = entry_count(raw)
        new_english = english_title_count(raw)
        new_bytes = len(data)
        summary = _format_summary(
            old_version=VERSION,
            new_version=new_version,
            old_entries=old_entries,
            new_entries=new_entries,
            old_english=old_english,
            new_english=new_english,
            old_bytes=old_bytes,
            new_bytes=new_bytes,
            digest=new_digest,
            broadcast_since=new_broadcast_since,
            anilist_queried=anilist_queried,
            anilist_updated=anilist_updated,
            anilist_cache_size=len(anilist_cache),
            anilist_warning=anilist_warning,
        )
        if args.summary_file:
            args.summary_file.parent.mkdir(parents=True, exist_ok=True)
            args.summary_file.write_text(summary, encoding="utf-8")
        print(summary)
        return

    if args.archive:
        blob = args.archive.read_bytes()
    else:
        blob = _http_get(URL)
    # Deterministic offline verification: always reads the checked-in cache
    # without calling AniList over the network.
    anilist_cache = load_anilist_cache(ANILIST_CACHE_PATH)
    raw = build(blob, anilist_titles=anilist_cache)
    if args.verify:
        if gzip.decompress(OUTPUT.read_bytes()) != raw:
            raise SystemExit("Snapshot does not match the pinned upstream release")
    else:
        OUTPUT.parent.mkdir(exist_ok=True, parents=True)
        data = compact(raw) if args.zopfli else gzip.compress(raw, compresslevel=9, mtime=0)
        OUTPUT.write_bytes(data)
    print(f"{entry_count(raw)} entries, {OUTPUT.stat().st_size} bytes")


if __name__ == "__main__":
    main()
