#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || ! "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
  printf 'Usage: %s TAG OUTPUT_DIR\n' "$0" >&2
  exit 2
fi

tag=$1
mkdir -p "$2"
output_dir=$(cd "$2" && pwd)
project=$(cd "$(dirname "$0")/../.." && pwd)
cd "$project"

version=${tag#v}
flutter pub get --enforce-lockfile
flutter build ios --release --no-pub --no-codesign --build-name="${version%%-*}" \
  --dart-define="SHIORI_VERSION=$version" --split-debug-info="$PWD/build/symbols/ios"

app=build/ios/iphoneos/Runner.app
plist="$app/Info.plist"
bundle_id=$(plutil -extract CFBundleIdentifier raw "$plist")
test "$(plutil -extract CFBundleShortVersionString raw "$plist")" = "${version%%-*}"
display_name=$(plutil -extract CFBundleDisplayName raw "$plist")
executable=$(plutil -extract CFBundleExecutable raw "$plist")
if [[ "$bundle_id" != io.shiori.nouveau.shiori || "$display_name" != Shiori ]]; then
  printf 'Unexpected application identity: %s (%s)\n' "$display_name" "$bundle_id" >&2
  exit 1
fi
if [[ -e "$app/embedded.mobileprovision" ]]; then
  printf 'Unexpected provisioning profile in the unsigned app\n' >&2
  exit 1
fi
xcrun lipo "$app/$executable" -verify_arch arm64
xcrun vtool -show-build "$app/$executable" | grep -E 'platform[[:space:]]+IOS$'

# These framework names match the vendored iOS video-default build in media_kit.
for framework in App Flutter ech_http Mpv Avcodec Avformat Avutil Avfilter Swscale Swresample Ass \
    Dav1d Freetype Fribidi Harfbuzz Png16 Mbedcrypto Mbedtls Mbedx509 Uchardet Xml2; do
  xcrun lipo "$app/Frameworks/$framework.framework/$framework" -verify_arch arm64
done

staging=$(mktemp -d "$output_dir/.shiori-ipa.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT
bundle="$staging/Payload/Runner.app"
mkdir "$staging/Payload"
ditto --norsrc "$app" "$bundle"
# Modern linkers may still add an ad hoc signature to the main executable.
if codesign --display "$bundle" >/dev/null 2>&1; then
  codesign --remove-signature "$bundle"
fi
rm -rf "$bundle/_CodeSignature"
cp tool/apple/PLAYER-LICENSES.txt "$bundle/Shiori-PLAYER-LICENSES.txt"
cp tool/apple/README.md "$bundle/Shiori-Player-Sources.md"

name="Shiori-$tag-ios-unsigned.ipa"
ditto -c -k --zlibCompressionLevel 9 --norsrc --keepParent "$staging/Payload" "$staging/$name"
unzip -tq "$staging/$name"
unzip -Z -1 "$staging/$name" > "$staging/entries.txt"
grep -Fx "Payload/Runner.app/$executable" "$staging/entries.txt"
grep -Fx 'Payload/Runner.app/Frameworks/Mpv.framework/Mpv' "$staging/entries.txt"
mv -f "$staging/$name" "$output_dir/$name"
printf 'Created %s\n' "$output_dir/$name"
