#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

target=tool/player/desktop_smoke.dart
evidence="$PWD/build/player-smoke"
mkdir -p "$evidence"
case "$(uname -s)" in
  Darwin)
    flutter build macos --no-pub --debug -t "$target"
    # The runner has the same app sandbox as the packaged application.
    cache="$HOME/Library/Containers/io.shiori.nouveau.shiori/Data/Library/Caches"
    mkdir -p "$cache"
    session=$(mktemp -d "$cache/shiori-smoke.XXXXXXXX")
    run=(build/macos/Build/Products/Debug/Shiori.app/Contents/MacOS/Shiori)
    ;;
  Linux)
    flutter build linux --no-pub --debug -t "$target"
    session=$(mktemp -d)
    export HOME="$session" XDG_CACHE_HOME="$session/cache"
    export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 NO_AT_BRIDGE=1
    run=(timeout 75s dbus-run-session -- xvfb-run -a build/linux/x64/debug/bundle/shiori)
    ;;
  *)
    echo "Expected macOS or Linux" >&2
    exit 2
    ;;
esac

finish() {
  if [[ -f "$session/error.txt" ]]; then
    cat "$session/error.txt" >&2
  fi
  if [[ -f "$session/stage.txt" ]]; then
    echo "Last stage: $(cat "$session/stage.txt")"
  fi
  rm -rf "$session"
}
trap finish EXIT
cp tool/player/color-bars.mp4 "$session/fixture.mp4"
SHIORI_SMOKE_DIR="$session" "${run[@]}"
test -s "$session/passed"
cp "$session/original.png" "$session/captioned.png" "$evidence/"
echo "Verified H.264 playback, original and captioned PNGs, resume and seek."
