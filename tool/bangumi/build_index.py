"""Build and maintain the optional local catalogue from the pinned CC BY 4.0 bangumi-data snapshot.

Only the data file is read from the npm archive. No installation, extraction of
paths or evaluation of package code is necessary.

Optionally enriches missing English/Romaji titles directly from AniList's
official public GraphQL API into the checked-in incremental cache
(`tool/bangumi/anilist_titles.tsv`), avoiding archived or ODbL-licensed
third-party aggregator datasets while keeping `--verify` 100% deterministic
without querying AniList.
"""

import argparse
import base64
import gzip
import hashlib
import io
import json
import os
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
    "# Format: <aniListId>\\t<english_or_romaji_title_or_-> (sorted numerically by ID).\n"
    "# A single '-' marks an ID checked on AniList with no usable Latin title (negative cache).\n"
)
NEGATIVE_CACHE_SENTINEL = "-"

PLATFORMS = ("bilibili", "acfun", "youku", "qq", "iqiyi", "mgtv")
SEMVER_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
TARBALL_PREFIX = "https://registry.npmjs.org/bangumi-data/-/bangumi-data-"
ANILIST_GRAPHQL_URL = "https://graphql.anilist.co"
MAX_TARBALL_BYTES = 16 << 20
MAX_ANILIST_BATCH_SIZE = 50
USER_AGENT = "shiori-bangumi-index-builder/1.0"
_LATIN_RE = re.compile(r"[A-Za-z]")
_CJK_RE = re.compile(r"[\u3040-\u30ff\u3400-\u9fff]")
_TYPE_RE = re.compile(r"^[a-zA-Z0-9_-]{1,24}$")
_TRANSIENT_HTTP_CODES = frozenset({429, 500, 502, 503, 504})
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
    sites = record.get("sites") if isinstance(record, dict) else None
    if not isinstance(sites, list):
        return set()
    return {
        number(x.get("id"))
        for x in sites
        if isinstance(x, dict) and x.get("site") == site and number(x.get("id"))
    }


def minute(iso):
    if not iso:
        return 0
    return int(datetime.fromisoformat(iso).timestamp() // 60)


def recommended_broadcast_since(items, current_since=BROADCAST_SINCE, *, now_year=None):
    """Keep a rolling 2-year window of weekly schedules without moving backward.

    Caps candidate years at `now_year + 1` so a single distant placeholder or
    upstream typo (e.g. 2030) cannot permanently wipe out active schedules.
    """
    reference_year = now_year if now_year is not None else datetime.now(UTC).year
    max_valid_year = reference_year + 1
    years = []
    for item in items:
        if not isinstance(item, dict) or not item.get("broadcast"):
            continue
        begin = str(item.get("begin") or "")
        if re.fullmatch(r"[0-9]{4}", begin[:4]):
            yr = int(begin[:4])
            if 2000 <= yr <= max_valid_year:
                years.append(yr)
    if not years:
        return current_since
    target = min(max(years), reference_year + 1) - 1
    current = int(current_since) if re.fullmatch(r"[0-9]{4}", current_since) else 2025
    return str(max(current, target))


def clean_cell(value):
    """Collapse whitespace and strip control characters so TSV rows never break."""
    return " ".join(str(value or "").split()).replace("\t", " ")


def clean_latin_title(value):
    """Return a clean single-line Latin/English title (including short titles like 'K' or 'X')."""
    cleaned = clean_cell(value)
    if not cleaned or cleaned == NEGATIVE_CACHE_SENTINEL:
        return ""
    if not _LATIN_RE.search(cleaned) or _CJK_RE.search(cleaned):
        return ""
    return cleaned


def load_anilist_cache(path=ANILIST_CACHE_PATH):
    """Load the checked-in incremental AniList ID -> English/Romaji title cache.

    Values are either a sanitized Latin title or `NEGATIVE_CACHE_SENTINEL` (`-`).
    """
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
        raw_val = parts[1].strip()
        if not al_id:
            continue
        if raw_val == NEGATIVE_CACHE_SENTINEL:
            mapping[al_id] = NEGATIVE_CACHE_SENTINEL
            continue
        title = clean_latin_title(raw_val)
        if title:
            mapping[al_id] = title
    return mapping


def render_anilist_cache(mapping):
    """Render the AniList cache sorted numerically by ID for minimal git diffs."""
    clean = {}
    for raw_id, raw_title in mapping.items():
        al_id = number(raw_id)
        if not al_id:
            continue
        if str(raw_title).strip() == NEGATIVE_CACHE_SENTINEL:
            clean[al_id] = NEGATIVE_CACHE_SENTINEL
            continue
        title = clean_latin_title(raw_title)
        if title:
            clean[al_id] = title
    lines = [f"{al_id}\t{clean[al_id]}\n" for al_id in sorted(clean, key=int)]
    return ANILIST_CACHE_HEADER + "".join(lines)


def _atomic_write_bytes(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
        os.replace(tmp_name, path)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def _atomic_write_text(path, text):
    _atomic_write_bytes(path, text.encode("utf-8"))


def save_anilist_cache(mapping, path=ANILIST_CACHE_PATH):
    """Write the AniList title cache atomically, sorted numerically by ID."""
    _atomic_write_text(path, render_anilist_cache(mapping))


def _first_translation(translations, key):
    if not isinstance(translations, dict):
        return ""
    values = translations.get(key)
    if isinstance(values, list) and values:
        return str(values[0] or "")
    return ""


def _unique_site_counts(items):
    return {
        site: Counter(i for item in items for i in identifiers(item, site))
        for site in ("bangumi", "mal", "aniList")
    }


def _unique_id(item, key, counts):
    values = identifiers(item, key)
    if len(values) != 1:
        return ""
    value = next(iter(values))
    return value if counts[key][value] == 1 else ""


def select_anilist_fetch_ids(items, cache, *, refresh_since_year=None):
    """Select unique AniList IDs needing English/Romaji titles.

    Matches `records()` eligibility strictly (requires unique bangumi ID and
    non-empty title), skips entries that already have a Latin title in
    `zh-Hans`, native `title`, or `en`, and orders **uncached entries first**
    (newest premiere date first) followed by cached recent-year refreshes
    (newest first) so cold backfills are never starved by refreshes.
    """
    counts = _unique_site_counts(items)
    uncached = []
    refreshes = []
    seen = set()
    for item in items:
        if not isinstance(item, dict):
            continue
        bgm = _unique_id(item, "bangumi", counts)
        translations = item.get("titleTranslate") or {}
        native_title = clean_cell(item.get("title"))
        primary_title = clean_cell(_first_translation(translations, "zh-Hans")) or native_title
        if not bgm or not primary_title:
            continue
        existing_en = clean_cell(_first_translation(translations, "en"))
        if existing_en:
            continue
        # Skip entries whose native or primary title is already clean Latin
        # (e.g. "SPY×FAMILY", "PLUTO") — TitleRow.bestEnglishTitle already uses it
        # and records() deduplicates identical titles out of column 10 anyway.
        if clean_latin_title(primary_title) or clean_latin_title(native_title):
            continue
        al_id = _unique_id(item, "aniList", counts)
        if not al_id or al_id in seen:
            continue
        begin = str(item.get("begin") or "")
        year = int(begin[:4]) if re.fullmatch(r"[0-9]{4}", begin[:4]) else 0
        is_cached = al_id in cache
        needs_refresh = refresh_since_year is not None and year >= refresh_since_year
        if is_cached and not needs_refresh:
            continue
        seen.add(al_id)
        entry = (begin[:10], int(al_id), al_id)
        (refreshes if is_cached else uncached).append(entry)

    uncached.sort(key=lambda row: (row[0], row[1]), reverse=True)
    refreshes.sort(key=lambda row: (row[0], row[1]), reverse=True)
    return [row[2] for row in uncached] + [row[2] for row in refreshes]


def pending_anilist_in_snapshot(
    output_path=OUTPUT,
    cache_path=ANILIST_CACHE_PATH,
    *,
    refresh_since_year=None,
):
    """Fast local count of AniList IDs in the checked-in snapshot needing sync."""
    if not output_path.exists():
        return 0
    raw = gzip.decompress(output_path.read_bytes()).decode("utf-8")
    lines = raw.splitlines()
    if len(lines) < 12:
        return 0
    cols = [line.split("\t") for line in lines[:12]]
    n = len(cols[0])
    cache = load_anilist_cache(cache_path)
    pending = 0
    for i in range(n):
        al_id = cols[1][i] if i < len(cols[1]) else ""
        if not al_id:
            continue
        en = cols[10][i] if i < len(cols[10]) else ""
        if en:
            continue
        title_cn = cols[8][i] if i < len(cols[8]) else ""
        title_jp = cols[9][i] if i < len(cols[9]) else ""
        if clean_latin_title(title_cn) or clean_latin_title(title_jp):
            continue
        date_str = cols[3][i] if i < len(cols[3]) else ""
        yr = int(date_str[:4]) if re.fullmatch(r"[0-9]{4}", date_str[:4]) else 0
        if al_id not in cache:
            pending += 1
        elif refresh_since_year is not None and yr >= refresh_since_year:
            pending += 1
    return pending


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
        remaining = response.headers.get("X-RateLimit-Remaining")
        reset = response.headers.get("X-RateLimit-Reset")
    payload = json.loads(data.decode("utf-8"))
    return payload, remaining, reset


def _parse_retry_after(headers, attempt):
    raw_wait = headers.get("Retry-After") if headers else None
    if raw_wait:
        try:
            return min(max(float(raw_wait), 2.0), 65.0)
        except ValueError:
            pass
    return min(15.0 * (attempt + 1), 65.0)


def _graphql_error_status(payload):
    errors = payload.get("errors") if isinstance(payload, dict) else None
    if not isinstance(errors, list) or not errors:
        return None, ""
    first = errors[0] if isinstance(errors[0], dict) else {}
    status = first.get("status")
    msg = str(first.get("message") or "GraphQL error")
    return status if isinstance(status, int) else None, msg


def fetch_anilist_titles(
    ids,
    *,
    batch_size=MAX_ANILIST_BATCH_SIZE,
    max_batches=None,
    sleep_seconds=2.2,
    max_retries=2,
    max_seconds=600.0,
    fetcher=None,
    sleeper=time.sleep,
    clock=time.monotonic,
):
    """Fetch official English (fallback Romaji) titles from AniList in batches.

    Returns `(resolved_map, attempted_count, warning)`:
    - `resolved_map` maps each queried ID to its clean Latin title, or to
      `NEGATIVE_CACHE_SENTINEL` (`-`) when AniList returned a valid batch
      response with no usable Latin title for that ID.
    - Soft-degrades on HTTP 429/5xx, GraphQL errors, malformed payloads,
      network failures, or exceeding `max_seconds` wall-clock budget, returning
      all batches completed so far so a partial run never blocks updates.
    """
    if not (1 <= batch_size <= MAX_ANILIST_BATCH_SIZE):
        raise ValueError(f"batch_size must be between 1 and {MAX_ANILIST_BATCH_SIZE}")
    if max_batches is not None and max_batches < 0:
        raise ValueError("max_batches must be >= 0")

    call = fetcher or _post_anilist_batch
    resolved = {}
    attempted = 0
    warning = ""
    batches = [ids[i : i + batch_size] for i in range(0, len(ids), batch_size)]
    if max_batches is not None:
        batches = batches[:max_batches]

    deadline = (clock() + max_seconds) if max_seconds is not None and max_seconds > 0 else None

    for idx, batch in enumerate(batches):
        if deadline is not None and clock() >= deadline:
            warning = (
                f"AniList wall-clock budget ({int(max_seconds)}s) reached after "
                f"{idx}/{len(batches)} batches (saved partial progress)"
            )
            return resolved, attempted, warning
        if idx > 0 and sleep_seconds > 0:
            sleeper(sleep_seconds)

        payload = None
        remaining = None
        for attempt in range(max_retries + 1):
            try:
                raw_resp = call(batch)
                if isinstance(raw_resp, tuple) and len(raw_resp) == 3:
                    payload, remaining, _ = raw_resp
                else:
                    payload, remaining = raw_resp, None
            except HTTPError as err:
                code = err.code
                headers = err.headers
                try:
                    err.close()
                except Exception:
                    pass
                if code in _TRANSIENT_HTTP_CODES and attempt < max_retries:
                    wait = _parse_retry_after(headers, attempt) if code == 429 else 3.0 * (attempt + 1)
                    if deadline is not None and clock() + wait >= deadline:
                        warning = f"AniList HTTP {code} near time budget after {idx}/{len(batches)} batches"
                        return resolved, attempted, warning
                    sleeper(wait)
                    continue
                warning = f"AniList HTTP {code} after {idx}/{len(batches)} batches (kept existing + partial cache)"
                return resolved, attempted, warning
            except (URLError, TimeoutError, OSError, ValueError, json.JSONDecodeError) as err:
                if attempt < max_retries:
                    sleeper(3.0 * (attempt + 1))
                    continue
                warning = f"AniList request failed ({type(err).__name__}) after {idx}/{len(batches)} batches"
                return resolved, attempted, warning

            if not isinstance(payload, dict):
                warning = f"Unexpected AniList response type at batch {idx + 1}/{len(batches)}"
                return resolved, attempted, warning

            gql_status, gql_msg = _graphql_error_status(payload)
            data_obj = payload.get("data")
            page_obj = data_obj.get("Page") if isinstance(data_obj, dict) else None
            media_list = page_obj.get("media") if isinstance(page_obj, dict) else None

            if media_list is None or not isinstance(media_list, list):
                if gql_status in _TRANSIENT_HTTP_CODES and attempt < max_retries:
                    wait = 15.0 * (attempt + 1) if gql_status == 429 else 3.0 * (attempt + 1)
                    if deadline is not None and clock() + wait >= deadline:
                        warning = f"AniList GraphQL {gql_status} near time budget after {idx}/{len(batches)} batches"
                        return resolved, attempted, warning
                    sleeper(wait)
                    continue
                detail = f": {gql_msg}" if gql_msg else ""
                warning = f"AniList returned no media list at batch {idx + 1}/{len(batches)}{detail}"
                return resolved, attempted, warning

            # Valid batch response received.
            attempted += len(batch)
            seen_in_batch = set()
            for media in media_list:
                if not isinstance(media, dict):
                    continue
                al_id = number(media.get("id"))
                if not al_id:
                    continue
                seen_in_batch.add(al_id)
                title_obj = media.get("title")
                if not isinstance(title_obj, dict):
                    title_obj = {}
                chosen = clean_latin_title(title_obj.get("english")) or clean_latin_title(
                    title_obj.get("romaji")
                )
                resolved[al_id] = chosen if chosen else NEGATIVE_CACHE_SENTINEL

            # Only negative-cache missing IDs when there were no GraphQL errors on the batch.
            if not gql_msg:
                for requested_id in batch:
                    if requested_id not in seen_in_batch:
                        resolved[requested_id] = NEGATIVE_CACHE_SENTINEL
            else:
                warning = f"AniList GraphQL warning on batch {idx + 1}: {gql_msg}"

            # Proactively cool down when X-RateLimit-Remaining hits 0.
            if remaining is not None:
                try:
                    if int(remaining) <= 1 and idx + 1 < len(batches):
                        sleeper(max(sleep_seconds, 5.0))
                except ValueError:
                    pass
            break

    return resolved, attempted, warning


def records(items, broadcast_since=BROADCAST_SINCE, anilist_titles=None):
    """An ID shared by several seasons is never evidence for an automatic match."""
    counts = _unique_site_counts(items)
    en_by_al = anilist_titles or {}

    for item in items:
        if not isinstance(item, dict):
            continue
        bgm = _unique_id(item, "bangumi", counts)
        translations = item.get("titleTranslate") or {}
        native_title = clean_cell(item.get("title"))
        title = clean_cell(_first_translation(translations, "zh-Hans")) or native_title
        if not bgm or not title:
            continue
        al_id = _unique_id(item, "aniList", counts)
        mal_id = _unique_id(item, "mal", counts)
        en_title = clean_cell(_first_translation(translations, "en"))
        if not en_title and al_id:
            cached_en = en_by_al.get(al_id, "")
            if cached_en and cached_en != NEGATIVE_CACHE_SENTINEL:
                en_title = clean_latin_title(cached_en)
        # Keep a single native spelling and the first credited translations.
        # Never infer a title or transliteration from a different season.
        names = {title}
        variants = []
        for text in (
            native_title,
            en_title,
            clean_cell(_first_translation(translations, "zh-Hant")),
        ):
            name = clean_cell(text)
            variants.append("" if name in names else name)
            names.add(name)
        sites = []
        raw_sites = item.get("sites")
        if isinstance(raw_sites, list):
            for listing in raw_sites:
                if not isinstance(listing, dict):
                    continue
                site = listing.get("site")
                code = str(listing.get("id") or "")
                if site in PLATFORMS and re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", code):
                    sites.append(f"{PLATFORMS.index(site)}{code}")
        raw_type = clean_cell(item.get("type")).lower()
        item_type = raw_type if _TYPE_RE.fullmatch(raw_type) else "other"
        begin = str(item.get("begin") or "")
        end_iso = str(item.get("end") or "")
        # Retain weekly broadcast timing where it can still help during an
        # outage. The compact index deliberately contains no episode guesses.
        first = end = 0
        match = re.fullmatch(r"R/([^/]+)/P7D", str(item.get("broadcast") or ""))
        if match and begin[:4] >= broadcast_since:
            first = minute(match.group(1))
            end = minute(end_iso)
        date = begin[:10].replace("-", "")
        if begin:
            start = datetime.fromtimestamp(minute(begin) * 60 + 9 * 3600, UTC)
            date = start.strftime("%Y%m%d")
        yield (
            bgm,
            al_id,
            mal_id,
            date,
            item_type,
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
    items = source.get("items") if isinstance(source, dict) else None
    if not isinstance(items, list):
        raise ValueError("Invalid bangumi-data payload: missing items list")
    return items


def build(blob, expected_digest=DIGEST, broadcast_since=BROADCAST_SINCE, anilist_titles=None):
    if expected_digest is not None and hashlib.sha256(blob).hexdigest() != expected_digest:
        raise ValueError("Unexpected bangumi-data package digest")
    items = extract_items(blob)
    rows = list(
        records(
            items,
            broadcast_since=broadcast_since,
            anilist_titles=anilist_titles,
        )
    )
    if not rows:
        return b""
    # Group like fields so gzip can reuse matches across many more titles.
    lines = [
        "\t".join(str(cell) for cell in column)
        for column in zip(*rows, strict=True)
    ]
    return ("\n".join(lines) + "\n").encode("utf-8")


def entry_count(raw):
    if not raw:
        return 0
    return raw.partition(b"\n")[0].count(b"\t") + 1


def english_title_count(raw):
    """Count rows with an explicit English column OR clean Latin native/primary title."""
    if not raw:
        return 0
    lines = raw.decode("utf-8").splitlines()
    if len(lines) < 12:
        return 0
    col_cn = lines[8].split("\t")
    col_jp = lines[9].split("\t")
    col_en = lines[10].split("\t")
    count = 0
    for i in range(len(col_en)):
        if col_en[i] or clean_latin_title(col_jp[i]) or clean_latin_title(col_cn[i]):
            count += 1
    return count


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
    if not isinstance(meta, dict):
        raise ValueError("Invalid npm registry metadata response")
    resolved = str(meta.get("version") or "")
    if not SEMVER_RE.fullmatch(resolved):
        raise ValueError(f"Unexpected upstream version: {resolved!r}")
    dist = meta.get("dist") or {}
    if not isinstance(dist, dict):
        raise ValueError("Missing dist block in npm metadata")
    tarball = str(dist.get("tarball") or "")
    expected_tarball = f"{TARBALL_PREFIX}{resolved}.tgz"
    if tarball != expected_tarball:
        raise ValueError(
            f"Unexpected tarball URL {tarball!r} (expected {expected_tarball!r})"
        )
    integrity = str(dist.get("integrity") or "").strip()
    if not integrity:
        raise ValueError(f"Missing dist.integrity for bangumi-data {resolved}")
    return {
        "version": resolved,
        "tarball": tarball,
        "integrity": integrity,
    }


def verify_integrity(blob, integrity):
    """Fail-closed npm Subresource Integrity verification (supports multi-hash SRI)."""
    tokens = str(integrity or "").split()
    if not tokens:
        raise ValueError("Missing npm integrity digest")
    checked = 0
    for token in tokens:
        algo, sep, encoded = token.partition("-")
        if sep != "-" or algo not in ("sha512", "sha256") or not encoded:
            continue
        checked += 1
        actual = base64.b64encode(hashlib.new(algo, blob).digest()).decode("ascii")
        if actual == encoded:
            return
    if checked == 0:
        raise ValueError(f"Unsupported integrity format: {integrity!r}")
    raise ValueError("npm integrity mismatch")


def _replace_once(text, pattern, replacement, label):
    updated, count = re.subn(pattern, replacement, text, count=0, flags=re.MULTILINE)
    if count != 1:
        raise ValueError(f"Could not update {label} (expected 1 match, found {count})")
    return updated


def prepare_pinned_file_updates(
    *,
    new_version,
    new_digest,
    new_broadcast_since,
    script_path=SCRIPT_PATH,
    title_index_path=TITLE_INDEX_PATH,
    notices_path=NOTICES_PATH,
):
    """Compute and validate all pinned file edits in memory before touching disk."""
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
    return [
        (script_path, script_text),
        (title_index_path, title_text),
        (notices_path, notices_text),
    ]


def update_pinned_files(
    *,
    new_version,
    new_digest,
    new_broadcast_since,
    script_path=SCRIPT_PATH,
    title_index_path=TITLE_INDEX_PATH,
    notices_path=NOTICES_PATH,
):
    """Atomically synchronize pinned snapshot version, digest, and attribution."""
    edits = prepare_pinned_file_updates(
        new_version=new_version,
        new_digest=new_digest,
        new_broadcast_since=new_broadcast_since,
        script_path=script_path,
        title_index_path=title_index_path,
        notices_path=notices_path,
    )
    for path, content in edits:
        _atomic_write_text(path, content)


def verify_pinned_metadata(
    expected_version=VERSION,
    *,
    title_index_path=TITLE_INDEX_PATH,
    notices_path=NOTICES_PATH,
):
    """Ensure TitleIndex.version and NOTICES match build_index.VERSION."""
    title_text = title_index_path.read_text(encoding="utf-8")
    if f"static const version = '{expected_version}';" not in title_text:
        raise ValueError(f"TitleIndex.version does not match {expected_version}")
    notices_text = notices_path.read_text(encoding="utf-8")
    if f"Source: bangumi-data {expected_version}, by the bangumi-data contributors" not in notices_text:
        raise ValueError(f"NOTICES Source version does not match {expected_version}")
    if f"https://www.npmjs.com/package/bangumi-data/v/{expected_version}" not in notices_text:
        raise ValueError(f"NOTICES npm URL does not match {expected_version}")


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
    anilist_attempted=0,
    anilist_updated=0,
    anilist_remaining=0,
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
        f"| Latin/English titles | {old_english} ({old_pct:.1f}%) | {new_english} ({new_pct:.1f}%) | {sign_en}{english_delta} |",
        f"| Compressed size (`bangumi.tsv.gz`) | {old_bytes:,} B | {new_bytes:,} B | {sign_b}{byte_delta:,} B |",
        f"| Broadcast schedule cutoff | `{BROADCAST_SINCE}` | `{broadcast_since}` | - |\n",
        f"- Tarball SHA-256: `{digest}`",
        f"- Upstream package: https://www.npmjs.com/package/bangumi-data/v/{new_version}",
        "- License: CC BY 4.0 (`NOTICES` updated automatically; supplemented English/Romaji titles sourced from AniList)",
        (
            f"- AniList incremental title cache (`tool/bangumi/anilist_titles.tsv`): "
            f"{anilist_cache_size} entries (attempted {anilist_attempted}, updated {anilist_updated}, remaining {anilist_remaining})"
        ),
    ]
    if anilist_warning:
        lines.append(f"- AniList sync note (soft-degraded): {anilist_warning}")
    return "\n".join(lines) + "\n"


def _non_negative_int(raw):
    val = int(raw)
    if val < 0:
        raise argparse.ArgumentTypeError("must be >= 0")
    return val


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    parser.add_argument(
        "--save-archive",
        type=Path,
        help="Optional path to save the downloaded bangumi-data tarball for reuse by --verify",
    )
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
        help="Incrementally fetch missing/recent-year English & Romaji titles from AniList GraphQL into anilist_titles.tsv",
    )
    parser.add_argument(
        "--anilist-max-batches",
        type=_non_negative_int,
        default=None,
        help="Optional cap on AniList GraphQL batches (50 IDs/batch) per run (>= 0)",
    )
    parser.add_argument(
        "--anilist-max-seconds",
        type=float,
        default=600.0,
        help="Wall-clock budget in seconds for AniList sync before soft-degrading (default: 600)",
    )
    parser.add_argument(
        "--allow-shrink",
        action="store_true",
        help="Allow overwriting the snapshot even if indexed entry count drops by > 20%%",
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
    args = parser.parse_args(argv)

    if args.verify and args.sync_anilist:
        raise SystemExit("--verify cannot be combined with --sync-anilist")
    if args.zopfli and shutil.which("zopfli") is None:
        raise SystemExit("--zopfli requested, but 'zopfli' binary is not on PATH")

    if args.check:
        release = fetch_npm_release(args.version)
        outdated = release["version"] != VERSION
        refresh_since = datetime.now(UTC).year - 1
        anilist_pending = (
            pending_anilist_in_snapshot(
                OUTPUT,
                ANILIST_CACHE_PATH,
                refresh_since_year=refresh_since,
            )
            if args.sync_anilist
            else 0
        )
        payload = {
            "current": VERSION,
            "latest": release["version"],
            "outdated": outdated,
            "tarball": release["tarball"],
            "anilist_pending": anilist_pending,
        }
        if args.json:
            print(json.dumps(payload))
        else:
            status = "update available" if outdated else "up to date"
            extra = f", {anilist_pending} AniList titles pending" if args.sync_anilist else ""
            print(f"bangumi-data {VERSION} -> {release['version']} ({status}{extra})")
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
            if args.save_archive:
                _atomic_write_bytes(args.save_archive, blob)
        new_digest = hashlib.sha256(blob).hexdigest()
        items = extract_items(blob)
        new_broadcast_since = recommended_broadcast_since(items, BROADCAST_SINCE)

        anilist_cache = load_anilist_cache(ANILIST_CACHE_PATH)
        anilist_attempted = 0
        anilist_updated = 0
        anilist_remaining = 0
        anilist_warning = ""
        cache_dirty = not ANILIST_CACHE_PATH.exists()
        if args.sync_anilist:
            refresh_since = datetime.now(UTC).year - 1
            fetch_ids = select_anilist_fetch_ids(
                items,
                anilist_cache,
                refresh_since_year=refresh_since,
            )
            if fetch_ids:
                fetched, anilist_attempted, anilist_warning = fetch_anilist_titles(
                    fetch_ids,
                    max_batches=args.anilist_max_batches,
                    max_seconds=args.anilist_max_seconds,
                )
                for aid, title in fetched.items():
                    if anilist_cache.get(aid) != title:
                        anilist_cache[aid] = title
                        anilist_updated += 1
                        cache_dirty = True
                anilist_remaining = max(0, len(fetch_ids) - anilist_attempted)

        raw = build(
            blob,
            expected_digest=new_digest,
            broadcast_since=new_broadcast_since,
            anilist_titles=anilist_cache,
        )
        new_entries = entry_count(raw)
        if new_entries == 0:
            raise SystemExit("Refusing to write empty catalogue snapshot")
        if not args.allow_shrink and old_entries > 0 and new_entries < old_entries * 0.8:
            raise SystemExit(
                f"Refusing to shrink catalogue from {old_entries} to {new_entries} entries "
                "(pass --allow-shrink to override)"
            )

        data = compact(raw) if args.zopfli else gzip.compress(raw, compresslevel=9, mtime=0)
        # Validate all pinned file edits in memory before touching disk so a
        # regex mismatch cannot leave a half-written workspace.
        pinned_edits = prepare_pinned_file_updates(
            new_version=new_version,
            new_digest=new_digest,
            new_broadcast_since=new_broadcast_since,
            script_path=SCRIPT_PATH,
            title_index_path=TITLE_INDEX_PATH,
            notices_path=NOTICES_PATH,
        )
        rendered_cache = render_anilist_cache(anilist_cache) if cache_dirty else None

        if rendered_cache is not None:
            _atomic_write_text(ANILIST_CACHE_PATH, rendered_cache)
        _atomic_write_bytes(OUTPUT, data)
        for path, content in pinned_edits:
            _atomic_write_text(path, content)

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
            anilist_attempted=anilist_attempted,
            anilist_updated=anilist_updated,
            anilist_remaining=anilist_remaining,
            anilist_cache_size=len(anilist_cache),
            anilist_warning=anilist_warning,
        )
        if args.summary_file:
            _atomic_write_text(args.summary_file, summary)
        print(summary)
        return

    if args.archive:
        blob = args.archive.read_bytes()
    else:
        blob = _http_get(URL)
    # Deterministic verification: reads the checked-in cache without calling AniList.
    anilist_cache = load_anilist_cache(ANILIST_CACHE_PATH)
    raw = build(
        blob,
        expected_digest=DIGEST,
        broadcast_since=BROADCAST_SINCE,
        anilist_titles=anilist_cache,
    )
    if args.verify:
        verify_pinned_metadata(
            VERSION,
            title_index_path=TITLE_INDEX_PATH,
            notices_path=NOTICES_PATH,
        )
        if gzip.decompress(OUTPUT.read_bytes()) != raw:
            raise SystemExit("Snapshot does not match the pinned upstream release")
    else:
        data = compact(raw) if args.zopfli else gzip.compress(raw, compresslevel=9, mtime=0)
        _atomic_write_bytes(OUTPUT, data)
    print(f"{entry_count(raw)} entries, {OUTPUT.stat().st_size} bytes")


if __name__ == "__main__":
    main()
