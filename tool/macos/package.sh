#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 || ! "$1" =~ ^[[:alnum:]][[:alnum:]._-]*$ ]]; then
  echo "Usage: $0 <release-tag> <output-directory>" >&2
  exit 2
fi

tag="$1"
mkdir -p "$2"
destination="$(cd "$2" && pwd)"
cd "$(dirname "$0")/../.."

scratch="$(mktemp -d "${TMPDIR:-/tmp}/shiori-macos.XXXXXXXX")"
pid=
cleanup() {
  if [[ -n "$pid" ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  rm -rf "$scratch"
}
trap cleanup EXIT

version=${tag#v}
flutter pub get --enforce-lockfile
dart --disable-dart-dev tool/prepare_ech.dart
flutter build macos --release --no-pub --build-name="${version%%-*}" \
  --dart-define="SHIORI_VERSION=$version" --split-debug-info="$PWD/build/symbols/macos"

app="build/macos/Build/Products/Release/Shiori.app"
executable="$app/Contents/MacOS/Shiori"
lipo "$executable" -verify_arch arm64 x86_64
codesign --verify --deep --strict --all-architectures "$app"

# Thin the universal build as a bundle. ditto keeps the framework links,
# resources and embedded code signatures with their selected Mach-O slices.
for arch in arm64 x86_64; do
  suffix=$arch
  if [[ "$arch" == x86_64 ]]; then suffix=x64; fi
  name="Shiori-$tag-macos-$suffix.zip"
  bundle="$scratch/$arch/Shiori.app"
  mkdir -p "$scratch/$arch"
  ditto --arch "$arch" "$app" "$bundle"
  ditto -c -k --zlibCompressionLevel 9 --sequesterRsrc --keepParent "$bundle" "$scratch/$name"
  ditto -x -k "$scratch/$name" "$scratch/unpacked-$arch"

  check="$scratch/unpacked-$arch/Shiori.app"
  plist="$check/Contents/Info.plist"
  frameworks="$check/Contents/Frameworks"
  test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$plist")" = io.shiori.nouveau.shiori
  test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")" = "${version%%-*}"
  codesign --verify --deep --strict "$check"
  # A loopback listener needs both App Sandbox networking entitlements.
  # Recent codesign displays DER entitlements as text unless XML is requested.
  codesign -d --entitlements - --xml "$check" > "$scratch/entitlements.plist"
  for permission in client server; do
    value=$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.network.$permission" "$scratch/entitlements.plist")
    test "$value" = true
  done
  test -s "$check/Contents/Resources/PLAYER-LICENSES.txt"
  test -s "$check/Contents/Resources/README.md"
  for binary in "$check/Contents/MacOS/Shiori" "$frameworks/App.framework/App" \
      "$frameworks/ech_http.framework/ech_http" \
      "$frameworks/FlutterMacOS.framework/FlutterMacOS" "$frameworks/Mpv.framework/Mpv"; do
    test "$(lipo -archs "$binary")" = "$arch"
  done
  # A transitive native asset can otherwise silently require a newer OS
  # than the app advertises. Apple silicon starts at Big Sur.
  minimum=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$plist")
  if [[ "$arch" == arm64 && "$minimum" == 10.* ]]; then minimum=11.0; fi
  for framework in "$frameworks"/*.framework; do
    binary="$framework/$(basename "$framework" .framework)"
    test "$(lipo -archs "$binary")" = "$arch"
    xcrun otool -l "$binary" | awk -v name="$binary" -v limit="$minimum" '
      function version(s, parts) {
        split(s, parts, "[.]")
        return parts[1] * 10000 + parts[2] * 100 + parts[3]
      }
      $1 == "cmd" { command = $2 }
      command == "LC_BUILD_VERSION" && $1 == "minos" { os = $2 }
      command == "LC_VERSION_MIN_MACOSX" && $1 == "version" { os = $2 }
      END {
        if (!os || version(os) > version(limit)) {
          print name, "requires", os, "expected macOS", limit, "or earlier" > "/dev/stderr"
          exit 1
        }
      }
    '
  done
  mv -f "$scratch/$name" "$destination/$name"
  shasum -a 256 "$destination/$name"
done

# Run the actual unpacked application for this runner's architecture.
executable="$scratch/unpacked-$(uname -m)/Shiori.app/Contents/MacOS/Shiori"
launch_log="$scratch/launch.log"
SHIORI_SMOKE_LAUNCH=1 "$executable" >"$launch_log" 2>&1 &
pid=$!
for ((attempt = 0; attempt < 30; attempt++)); do
  if ! kill -0 "$pid" 2>/dev/null; then
    break
  fi
  if grep -qx 'Shiori first frame ready' "$launch_log"; then
    break
  fi
  sleep 1
done
if ! kill -0 "$pid" 2>/dev/null || ! grep -qx 'Shiori first frame ready' "$launch_log"; then
  cat "$launch_log" >&2
  echo "Packaged Shiori did not reach its first Flutter frame" >&2
  exit 1
fi
