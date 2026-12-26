"""Collect the default Android player sources and notices without publishing."""

import argparse
import hashlib
import sys
import tempfile
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True

from build_mpv import SOURCES, fetch

# media-kit v1.1.7, buildscripts/include/depinfo.sh, default branch of
# the dependency tree. The optional encoders-gpl inputs are not linked.
SOURCES_ONLY = {name: pair for name, pair in SOURCES.items() if name.endswith((".tar.gz", ".diff"))}
SOURCES_ONLY.update(
    {
        "dav1d-1.2.0.tar.gz": (
            "https://codeload.github.com/videolan/dav1d/tar.gz/refs/tags/1.2.0",
            "88669c6113ddfda068f03bf8e864e4e6a1ea2e2480afec86d1bf91a8c600e79d",
        ),
        "freetype-2.13.0.tar.gz": (
            "https://codeload.github.com/freetype/freetype/tar.gz/refs/tags/VER-2-13-0",
            "a683f1091aee95d2deaca9292d976f87415610b8ae1ea186abeebcb08e83ab12",
        ),
        "fribidi-1.0.12.tar.gz": (
            "https://codeload.github.com/fribidi/fribidi/tar.gz/refs/tags/v1.0.12",
            "2e9e859876571f03567ac91e5ed3b5308791f31cda083408c2b60fa1fe00a39d",
        ),
        "harfbuzz-7.2.0.tar.gz": (
            "https://codeload.github.com/harfbuzz/harfbuzz/tar.gz/refs/tags/7.2.0",
            "a58446480a2216b0f01f897c635e18e75faf3d40a3b8ee953ce72cf77c9118ac",
        ),
        "libxml2-2.10.3.tar.gz": (
            "https://codeload.github.com/GNOME/libxml2/tar.gz/refs/tags/v2.10.3",
            "3f9fb74bb02049f3454892c88d3e57a23e30a88a7d444a80064625af2f543898",
        ),
        "mbedtls-3.4.0.tar.gz": (
            "https://codeload.github.com/Mbed-TLS/mbedtls/tar.gz/refs/tags/v3.4.0",
            "1b899f355022e8d02c4d313196a0a16af86c5a692456fa99d302915b8cf0320a",
        ),
        "media-kit-android-helper-42054e5d479f39ccbb0ae604862e2bcaf59b74c2.tar.gz": (
            "https://codeload.github.com/media-kit/media-kit-android-helper/tar.gz/42054e5d479f39ccbb0ae604862e2bcaf59b74c2",
            "53ea71476d1cbc9a5d63d4898c6b027af4ccb6525800c7b42e267e6128652423",
        ),
    }
)


def store(archive, name, data, checksums):
    # Use fixed timestamps, stable order and the exact upstream archive bytes.
    item = zipfile.ZipInfo(name, date_time=(2025, 10, 4, 13, 11, 32))
    item.external_attr = 0o100644 << 16
    archive.writestr(item, data)
    checksums.append(f"{hashlib.sha256(data).hexdigest()}  {name}\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New source archive (.zip)")
    parser.add_argument("--cache", type=Path, help="Optional persistent input cache")
    parser.add_argument("--notices", type=Path, help="Shiori's root NOTICES")
    parser.add_argument("--guide", type=Path, help="Native build and relinking guide")
    parser.add_argument("--pack", type=Path, help="Include the exact APS2 packing tool, if used")
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Output already exists")
    here = Path(__file__).resolve().parent
    notices = args.notices or here.parents[1] / "NOTICES"
    guide = args.guide or here / "README.md"
    files = {
        "NOTICES": notices,
        "tool/android/README.md": guide,
        "tool/android/ffmpeg-hls.patch": here / "ffmpeg-hls.patch",
        "tool/android/build_mpv.py": here / "build_mpv.py",
        "tool/android/collect_native_sources.py": Path(__file__).resolve(),
    }
    pack = args.pack or here / "pack_libraries.dart"
    if args.pack or pack.is_file():
        files["tool/android/pack_libraries.dart"] = pack
    for path in files.values():
        if not path.is_file():
            parser.error(f"Missing {path}")
    with tempfile.TemporaryDirectory(prefix="shiori-sources-") as directory:
        cache = args.cache or Path(directory)
        fetch(cache, SOURCES_ONLY)
        for name in SOURCES_ONLY:
            files[f"sources/{name}"] = cache / name
        args.output.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(args.output, "x") as archive:
            checksums = []
            for name, path in sorted(files.items()):
                store(archive, name, path.read_bytes(), checksums)
            origins = "".join(f"{name}  {SOURCES_ONLY[name][0]}\n" for name in sorted(SOURCES_ONLY))
            store(archive, "ORIGINS.txt", origins.encode(), checksums)
            store(archive, "SHA256SUMS.txt", "".join(checksums).encode(), checksums)
        print(
            f"{len(SOURCES_ONLY)} source inputs in {args.output} ({args.output.stat().st_size} bytes)"
        )


if __name__ == "__main__":
    main()
