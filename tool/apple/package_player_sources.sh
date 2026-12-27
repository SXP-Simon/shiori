#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || ! "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
  printf 'Usage: %s TAG OUTPUT_DIR\n' "$0" >&2
  exit 2
fi

tag=$1
mkdir -p "$2"
output_dir=$(cd "$2" && pwd)
script_dir=$(cd "$(dirname "$0")" && pwd)
staging=$(mktemp -d "$output_dir/.shiori-apple-source.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT

root="$staging/apple-player-sources"
upstream="$root/libmpv-darwin-build"
mkdir -p "$upstream"
commit=4286f5557bdccc0747030e3c376ce5cd160a96a0
curl -fLsS --retry 3 --connect-timeout 20 --max-time 300 \
  "https://codeload.github.com/media-kit/libmpv-darwin-build/tar.gz/$commit" \
  -o "$staging/darwin.tar.gz"
printf '%s  %s\n' 092a4bc3dcabcd1d9f931e98664616093e6cad969ddf9be03bf259c1c23bd8e0 \
  "$staging/darwin.tar.gz" | shasum -a 256 -c -
tar -xzf "$staging/darwin.tar.gz" -C "$upstream" --strip-components=1

python3 - "$upstream" <<'PY'
from concurrent.futures import ThreadPoolExecutor
from configparser import ConfigParser
from hashlib import sha256
from pathlib import Path
import re
import subprocess
import sys
import tarfile
from urllib.parse import urlparse

project = Path(sys.argv[1])
downloads = project / "build/intermediate/downloads"
downloads.mkdir(parents=True)
package_cache = project / "meson-packagecache"
package_cache.mkdir()

# The matching upstream lockfile has one flat mapping per dependency.
locked = (project / "downloads.lock").read_text()
locked = re.sub(r"^([\w-]+):$", r"[\1]", locked, flags=re.M)
deps = ConfigParser(interpolation=None)
deps.read_string(locked)

files = []
for dep in deps.sections():
    version = deps[dep]["version"].strip('"')
    url = deps[dep]["url"]
    extension = "".join(Path(urlparse(url).path).suffixes[-2:])
    files.append((url, downloads / f"{dep}-{version}{extension}", deps[dep]["sha256"]))

def download(item):
    url, target, checksum = item
    subprocess.run(
        ["curl", "-fLsS", "--retry", "3", "--connect-timeout", "20",
         "--max-time", "300", url, "-o", str(target)],
        check=True,
    )
    with target.open("rb") as archive:
        digest = sha256()
        for chunk in iter(lambda: archive.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != checksum:
        raise ValueError(f"Unexpected SHA-256 for {target.name}")
    print(f"Verified {target.name}", flush=True)

# Some build networks cannot connect to freedesktop.org. The MacPorts
# distfile is a byte-for-byte mirror of this exact release. Never replace
# the digest from the upstream lock or accept a mismatched archive.
def download_locked(item):
    url, target, checksum = item
    try:
        download(item)
    except (subprocess.CalledProcessError, ValueError):
        if url != "https://pkgconfig.freedesktop.org/releases/pkg-config-0.29.2.tar.gz":
            raise
        mirror = "https://distfiles.macports.org/pkgconfig/pkg-config-0.29.2.tar.gz"
        print("Retrying pkg-config from MacPorts", flush=True)
        download((mirror, target, checksum))

with ThreadPoolExecutor(max_workers=6) as workers:
    list(workers.map(download_locked, files))

# FreeType's Meson subproject fetches libpng outside the main download lock.
# Include its locked zlib fallback too, even though the release uses Apple's zlib.
with tarfile.open(downloads / "freetype-2.13.2.tar.xz") as freetype:
    for subproject in ("libpng", "zlib"):
        path = f"freetype-2.13.2/subprojects/{subproject}.wrap"
        wrap = ConfigParser(interpolation=None)
        with freetype.extractfile(path) as source:
            wrap.read_string(source.read().decode())
        spec = wrap["wrap-file"]
        for kind in ("source", "patch"):
            url = spec[f"{kind}_url"].replace("http://", "https://", 1)
            target = package_cache / spec[f"{kind}_filename"]
            checksum = spec[f"{kind}_hash"]
            # Some hosts return an HTML challenge with HTTP 200. Meson's
            # upstream mirror must pass the very same pinned hash.
            try:
                download((url, target, checksum))
            except (subprocess.CalledProcessError, ValueError):
                mirror = spec.get(f"{kind}_fallback_url")
                if not mirror or not mirror.startswith("https://"):
                    raise
                print(f"Retrying {target.name} from its Meson mirror", flush=True)
                download((mirror, target, checksum))
PY

cp "$script_dir/README.md" "$script_dir/PLAYER-LICENSES.txt" "$root/"
name="Shiori-$tag-apple-player-sources.zip"
(cd "$staging" && zip -q -r "$name" apple-player-sources)
unzip -tq "$staging/$name"
mv -f "$staging/$name" "$output_dir/$name"
printf 'Created %s\n' "$output_dir/$name"
