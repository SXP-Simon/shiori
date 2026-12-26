"""Compare two signed APKs, counting every byte, including ZIP framing and signing."""

import argparse
import csv
import hashlib
import struct
import zipfile
from collections import Counter
from pathlib import Path
from typing import NamedTuple


def group(path: str) -> str:
    name = path.rsplit("/", 1)[-1]
    if path.startswith("lib/"):
        return name
    if name.startswith(("LXGWWenKai", "ShioriText-")):
        return "WenKai (Regular + Medium)"
    if name.startswith("Playfair"):
        return "Playfair Display"
    if name.endswith((".ttf", ".otf")):
        return "Icon fonts"
    if "media_kit/assets/web/" in path:
        return "media_kit web"
    if name.endswith(".dex"):
        return "DEX"
    if name in ("NOTICES.Z", "LICENSE.txt"):
        return "Licenses"
    if path.startswith("assets/"):
        return "Other assets"
    if path in ("AndroidManifest.xml", "resources.arsc") or path.startswith("res/"):
        return "Android resources"
    return "Other metadata"


class Entry(NamedTuple):
    raw_B: int = 0
    apk_B: int = 0
    method: str = ""
    data_offset: int | None = None
    sha256: str = ""


def inventory(apk: Path):
    entries = {}
    sizes = Counter()
    methods = {zipfile.ZIP_STORED: "store", zipfile.ZIP_DEFLATED: "deflate"}
    with zipfile.ZipFile(apk) as archive, apk.open("rb") as stream:
        for item in archive.infolist():
            name = item.filename
            if name in entries:
                raise ValueError(f"Duplicate ZIP entry {name} in {apk}")
            # Use the local header, whose extra field includes alignment padding.
            stream.seek(item.header_offset + 26)
            length, extra = struct.unpack("<HH", stream.read(4))
            offset = stream.tell() + length + extra
            with archive.open(item) as data:
                sha = hashlib.file_digest(data, "sha256").hexdigest()
            entries[name] = Entry(
                item.file_size, item.compress_size, methods[item.compress_type], offset, sha
            )
            sizes[group(name)] += item.compress_size

    total = apk.stat().st_size
    framing = total - sum(sizes.values())
    if framing < 0:
        raise ValueError(f"Overlapping ZIP data in {apk}")
    sizes["ZIP & signing"] = framing
    sizes["Total"] = total
    return sizes, entries


def compare(before: Path, after: Path, prefix: Path):
    old, a = inventory(before)
    new, b = inventory(after)
    prefix.parent.mkdir(parents=True, exist_ok=True)
    with Path(f"{prefix}-groups.csv").open("w", newline="", encoding="utf-8") as out:
        writer = csv.writer(out)
        writer.writerow(["module", "baseline_B", "final_B", "saved_B", "reduction_percent"])
        for name in sorted(old.keys() | new.keys(), key=lambda k: (-max(old[k], new[k]), k)):
            saved = old[name] - new[name]
            percent = round(100 * saved / old[name], 4) if old[name] else ""
            row = [name, old[name], new[name], saved, percent]
            writer.writerow(row)
            print(*row)

    with Path(f"{prefix}-files.csv").open("w", newline="", encoding="utf-8") as out:
        writer = csv.writer(out)
        fields = [f"{side}_{key}" for side in ("before", "after") for key in Entry._fields]
        writer.writerow(["module", "entry", *fields, "saved_B"])
        for name in sorted(a.keys() | b.keys()):
            x, y = a.get(name, Entry()), b.get(name, Entry())
            writer.writerow([group(name), name, *x, *y, x.apk_B - y.apk_B])
        label = "ZIP & signing"
        x, y = Entry(apk_B=old[label]), Entry(apk_B=new[label])
        writer.writerow([label, "", *x, *y, x.apk_B - y.apk_B])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("prefix", type=Path, help="Output path without -groups.csv or -files.csv")
    args = parser.parse_args()
    compare(args.before, args.after, args.prefix)
