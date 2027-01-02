#!/usr/bin/env bash
set -euo pipefail
umask 022

if [[ $# != 3 ]]; then
  echo "Usage: $0 TAG FLUTTER_BUNDLE OUTPUT_DIRECTORY" >&2
  exit 2
fi

tag=$1
bundle=$(realpath "$2")
output=$(realpath -m "$3")
if [[ ! "$tag" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)(-([0-9A-Za-z]+([.-][0-9A-Za-z]+)*))?$ ]]; then
  echo "Expected a release tag such as v0.0.5 or v0.0.5-pre.1." >&2
  exit 2
fi
version=${BASH_REMATCH[1]}
prerelease=${BASH_REMATCH[3]}
if [[ -n "$prerelease" ]]; then
  version+="~${prerelease//-/.}"
fi

if [[ "$(dpkg --print-architecture)" != amd64 || ! -x "$bundle/shiori" ||
      ! -f "$bundle/lib/libapp.so" || ! -f "$bundle/lib/libflutter_linux_gtk.so" ||
      ! -f "$bundle/lib/libech_http.so" || ! -d "$bundle/data/flutter_assets" ]]; then
  echo "Build the x64 Flutter release bundle before packaging." >&2
  exit 2
fi
if [[ "$output/" == "$bundle/"* ]]; then
  echo "Choose an output directory outside the Flutter bundle." >&2
  exit 2
fi

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
desktop_id=io.shiori.nouveau.shiori
stage=$(mktemp -d)
mkdir -p "$output"
artifact="$output/Shiori-$tag-linux-x64.deb"
tmp_artifact=$(mktemp "$output/.shiori.XXXXXX")
trap 'rm -rf -- "$stage"; rm -f -- "$tmp_artifact"' EXIT

pkg="$stage/debian/shiori"
app="$pkg/usr/lib/shiori"
install -d "$app" "$pkg/DEBIAN" "$pkg/usr/bin" \
  "$pkg/usr/share/applications" "$pkg/usr/share/doc/shiori" \
  "$pkg/usr/share/icons/hicolor/256x256/apps"
cp -a "$bundle/." "$app/"
# cp -a preserves links. Keep the filter's writes inside this staging copy.
if [[ -n $(find "$app/data" -type l -print -quit) ]]; then
  echo "Unexpected link in the Flutter data directory." >&2
  exit 1
fi
dart "$repo/tool/android/filter_assets.dart" "$app/data/flutter_assets"
ln -s ../lib/shiori/shiori "$pkg/usr/bin/shiori"
install -m 644 "$repo/linux/resources/$desktop_id.desktop" "$pkg/usr/share/applications/"
install -m 644 "$repo/linux/resources/$desktop_id.png" "$pkg/usr/share/icons/hicolor/256x256/apps/"
install -m 644 "$repo/linux/resources/copyright" "$pkg/usr/share/doc/shiori/"
chmod -R go+rX "$pkg"

# dpkg-shlibdeps uses the host distribution's ABI versions, including libmpv
# linked by the Linux video plugin.
cd "$stage"
cat > debian/control <<'CONTROL'
Source: shiori
Section: video
Priority: optional
Maintainer: SXP-Simon <SXP-Simon@users.noreply.github.com>

Package: shiori
Architecture: amd64
Description: Anime player and AniList client
CONTROL
mapfile -d '' libraries < <(find "$app/lib" -maxdepth 1 -type f -name '*.so' -print0)
dependencies=$(dpkg-shlibdeps -O -l"$app/lib" -S"$pkg" "$app/shiori" "${libraries[@]}")
dependencies=${dependencies#shlibs:Depends=}
if [[ -z "$dependencies" ]]; then
  echo "Could not determine the bundle's shared library dependencies." >&2
  exit 1
fi
# The GTK graphics stack opens libGLESv2.so.2 at runtime. It is invisible
# to dpkg-shlibdeps, and a minimal desktop can have EGL without GLES.
if [[ ! "$dependencies" =~ (^|,[[:space:]]*)libgles2([[:space:]]|,|$) ]]; then
  dependencies+=", libgles2"
fi
cat > "$pkg/DEBIAN/control" <<CONTROL
Package: shiori
Version: $version
Architecture: amd64
Section: video
Priority: optional
Maintainer: SXP-Simon <SXP-Simon@users.noreply.github.com>
Installed-Size: $(du -sk "$pkg" | cut -f1)
Depends: $dependencies
Suggests: gnome-keyring
Homepage: https://github.com/umbrae-lab/shiori
Description: Anime player and AniList client
 Browse anime, track watch progress, and connect to AniList.
CONTROL

dpkg-deb -Zxz --threads-max=2 --root-owner-group --build "$pkg" "$tmp_artifact"
dpkg-deb --info "$tmp_artifact"
chmod 644 "$tmp_artifact"
mv -f -- "$tmp_artifact" "$artifact"
printf '%s\n' "$artifact"
