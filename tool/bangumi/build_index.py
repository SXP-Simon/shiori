"""Build the optional local catalogue from the pinned CC BY 4.0 bangumi-data snapshot.

Only the data file is read from the npm archive. No installation, extraction of
paths or evaluation of package code is necessary.
"""

import argparse
import csv
import gzip
import hashlib
import io
import json
import re
import subprocess
import tarfile
import tempfile
from collections import Counter
from datetime import UTC, datetime
from pathlib import Path
from urllib.request import urlopen

VERSION = "0.3.242"
URL = f"https://registry.npmjs.org/bangumi-data/-/bangumi-data-{VERSION}.tgz"
DIGEST = "461917815274df54396c294fbf455cf32825b8ed0b1976cba8f276be2d31a61a"
OUTPUT = Path(__file__).resolve().parents[2] / "assets/catalog/bangumi.tsv.gz"
PLATFORMS = ("bilibili", "acfun", "youku", "qq", "iqiyi", "mgtv")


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


def records(items):
    """An ID shared by several seasons is never evidence for an automatic match."""
    counts = {
        site: Counter(i for item in items for i in identifiers(item, site))
        for site in ("bangumi", "mal", "aniList")
    }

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
        # Keep a single native spelling and the first credited translations.
        # Never infer a title or transliteration from a different season.
        names = {title}
        variants = []
        for text in (
            item["title"],
            (translations.get("en") or [""])[0],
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
        if match and item["begin"][:4] >= "2025":
            first = minute(match.group(1))
            end = minute(item["end"])
        date = item["begin"][:10].replace("-", "")
        if item["begin"]:
            start = datetime.fromtimestamp(minute(item["begin"]) * 60 + 9 * 3600, UTC)
            date = start.strftime("%Y%m%d")
        yield (
            bgm,
            unique(item, "aniList"),
            unique(item, "mal"),
            date,
            item["type"],
            first or "",
            end or "",
            ",".join(sites),
            title,
            *variants,
        )


def build(blob):
    if hashlib.sha256(blob).hexdigest() != DIGEST:
        raise ValueError("Unexpected bangumi-data package digest")
    with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as archive:
        source = json.load(archive.extractfile("package/dist/data.json"))
    buf = io.StringIO()
    writer = csv.writer(
        buf, delimiter="\t", quoting=csv.QUOTE_NONE, quotechar=None, lineterminator="\n"
    )
    # Group like fields so gzip can reuse matches across many more titles.
    writer.writerows(zip(*records(source["items"]), strict=True))
    return buf.getvalue().encode("utf-8")


def compact(raw):
    """Emit standard gzip so every platform can use its existing decoder."""
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "bangumi.tsv"
        source.write_bytes(raw)
        data = subprocess.check_output(["zopfli", "--gzip", "--i80", "-c", str(source)])
    if gzip.decompress(data) != raw:
        raise ValueError("Catalogue changed during compression")
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify", action="store_true")
    mode.add_argument(
        "--zopfli", action="store_true", help="Recreate the compact checked-in gzip with Zopfli"
    )
    args = parser.parse_args()
    if args.archive:
        blob = args.archive.read_bytes()
    else:
        with urlopen(URL, timeout=40) as response:
            blob = response.read(4 << 20)
    raw = build(blob)
    if args.verify:
        if gzip.decompress(OUTPUT.read_bytes()) != raw:
            raise SystemExit("Snapshot does not match the pinned upstream release")
    else:
        OUTPUT.parent.mkdir(exist_ok=True, parents=True)
        data = compact(raw) if args.zopfli else gzip.compress(raw, compresslevel=9, mtime=0)
        OUTPUT.write_bytes(data)
    count = raw.partition(b"\n")[0].count(b"\t") + 1
    print(f"{count} entries, {OUTPUT.stat().st_size} bytes")


if __name__ == "__main__":
    main()
