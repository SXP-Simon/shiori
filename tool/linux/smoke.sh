#!/usr/bin/env bash
set -euo pipefail

if (( $# > 1 )); then
  echo "Usage: $0 [SHIORI_EXECUTABLE]" >&2
  exit 2
fi
app=$(realpath "${1:-$(command -v shiori)}")
if [[ ! -f "$app" || ! -x "$app" ]]; then
  echo "Provide the path to the installed or extracted Shiori executable." >&2
  exit 2
fi

session=$(mktemp -d)
trap 'rm -rf -- "$session"' EXIT
export HOME="$session"
export XDG_CACHE_HOME="$session/cache"
export XDG_CONFIG_HOME="$session/config"
export XDG_DATA_HOME="$session/data"
export XDG_RUNTIME_DIR="$session/run"
export XDG_STATE_HOME="$session/state"
install -d -m 700 "$XDG_RUNTIME_DIR"
export GDK_BACKEND=x11
export LIBGL_ALWAYS_SOFTWARE=1
export NO_AT_BRIDGE=1

timeout 45s dbus-run-session -- xvfb-run -a bash -euc '
  app=$1
  log="$HOME/shiori.log"
  "$app" "shiori://anilist/recommendations" >"$log" 2>&1 &
  runner=$!
  trap '\''status=$?; kill "$runner" 2>/dev/null || true; if (( status )); then cat "$log" >&2; fi'\'' EXIT

  # The GTK runner maps the full-size window after Flutter paints its first frame.
  visible_window() {
    local id
    id=$(xwininfo -root -tree | awk '\''/"Shiori":.*1280x720/ { print $1; exit }'\'')
    [[ -n "$id" ]] && xwininfo -id "$id" | grep -Fq "Map State: IsViewable"
  }

  until visible_window; do
    kill -0 "$runner"
    sleep 0.25
  done
  # Exercise the X11 framebuffer resize path before the second activation.
  id=$(xdotool search --onlyvisible --name "^Shiori$")
  for width in 390 392 390 1280; do
    height=844
    if (( width == 1280 )); then height=720; fi
    xdotool windowsize --sync "$id" "$width" "$height"
    sleep 0.5
    kill -0 "$runner"
    xwininfo -id "$id" | grep -Fq "Width: $width"
  done

  timeout 5s "$app" "shiori://anilist/forum"
  kill -0 "$runner"
  visible_window
  test "$(xwininfo -root -tree | grep -c "\"Shiori\":.*1280x720")" -eq 1
  echo "Shiori rendered its Flutter window, resized and responded to URI activation."
' shiori-smoke "$app"
