#!/usr/bin/env bash
set -euo pipefail

project=$(cd "$(dirname "$0")/../.." && pwd)
cd "$project"

bundle_id=io.shiori.nouveau.shiori
screenshots=build/ios-smoke
mkdir -p "$screenshots"
rm -f "$screenshots"/{cold,warm,failed,original,captioned}.png

# Booting a new simulator concurrently can stall Xcode's settings query on
# a hosted Mac. Complete the simulator build before starting CoreSimulator.
build_simulator() {
  flutter build ios --simulator --debug --no-pub --target=tool/ios/simulator_smoke.dart
}
if ! build_simulator 2>&1 | tee "$screenshots/build.log"; then
  grep -Fq 'missing expected TARGET_BUILD_DIR' "$screenshots/build.log" || exit 1
  echo "Retrying the transient Xcode build settings query"
  build_simulator
fi

# Use a disposable simulator. The host's installed apps and link preferences
# must not be changed by a test, even when running locally.
read -r model runtime < <(xcrun simctl list devices available -j | python3 -c '
import json
import sys

runtimes = json.load(sys.stdin)["devices"]
for runtime in sorted(runtimes, reverse=True):
    if ".iOS-" in runtime:
        for device in runtimes[runtime]:
            model = device["deviceTypeIdentifier"]
            if model.startswith("com.apple.CoreSimulator.SimDeviceType.iPhone-"):
                print(model, runtime)
                sys.exit()
sys.exit("No available iPhone Simulator")
')
device=$(xcrun simctl create "Shiori smoke $$" "$model" "$runtime")
echo "Testing $model on $runtime"
evidence=
finish() {
  local status=$?
  if [[ $status -ne 0 && -n "$evidence" ]]; then
    for event in started cold warm capture; do
      if [[ -s "$evidence-$event" ]]; then
        printf '%s PID: %s\n' "$event" "$(cat "$evidence-$event")" >&2
      fi
    done
    if [[ -s "$evidence-capture-stage" ]]; then
      printf 'Last capture stage: %s\n' "$(cat "$evidence-capture-stage")" >&2
    fi
    for image in original captioned; do
      if [[ -s "$evidence-$image.png" ]]; then
        cp "$evidence-$image.png" "$screenshots/$image.png" || true
      fi
    done
    xcrun simctl io "$device" screenshot "$screenshots/failed.png" >&2 || true
    xcrun simctl spawn "$device" log show --last 2m --style compact \
      --predicate 'process == "Runner" AND (eventMessage CONTAINS "Shiori" OR messageType == error OR messageType == fault)' \
      | tail -60 >&2 || true
  fi
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device"
}
trap finish EXIT

xcrun simctl bootstatus "$device" -b >"$screenshots/boot.log" 2>&1 || {
  tail -20 "$screenshots/boot.log"
  exit 1
}
xcrun simctl install "$device" build/ios/iphonesimulator/Runner.app
container=$(xcrun simctl get_app_container "$device" "$bundle_id" data)
evidence="$container/tmp/shiori-smoke"

# Preselect only this app as the destination of simctl's shiori:// links.
# Expo CLI uses the same simulator preference (start/platforms/ios/simctl.ts).
# It is not an app setting and never enters the IPA.
xcrun simctl spawn "$device" defaults write com.apple.launchservices.schemeapproval \
  'com.apple.CoreSimulator.CoreSimulatorBridge-->shiori' -string "$bundle_id"

await_evidence() {
  local event=$1
  for ((attempt = 0; attempt < 90; attempt++)); do
    if [[ -s "$evidence-capture-error" ]]; then
      cat "$evidence-capture-error" >&2
      return 1
    fi
    if [[ -s "$evidence-$event" ]]; then
      cat "$evidence-$event"
      return
    fi
    sleep 1
  done
  printf 'Timed out waiting for simulator evidence: %s.\n' "$event" >&2
  return 1
}

xcrun simctl terminate "$device" "$bundle_id" >/dev/null 2>&1 || true
cp tool/player/color-bars.mp4 "$evidence-fixture.mp4"

# Only the incoming URL may start the app in the cold test.
xcrun simctl openurl "$device" shiori://anilist/anime/1
pid=$(await_evidence cold)
[[ "$pid" =~ ^[0-9]+$ && "$pid" == "$(cat "$evidence-started")" ]]
kill -0 "$pid"
xcrun simctl io "$device" screenshot "$screenshots/cold.png"

xcrun simctl openurl "$device" shiori://anilist/character/1
[[ "$(await_evidence warm)" == "$pid" ]]
kill -0 "$pid"
xcrun simctl io "$device" screenshot "$screenshots/warm.png"
printf 'Verified the cold anime route and warm character route in the same process (%s).\n' "$pid"

touch "$evidence-capture-request"
[[ "$(await_evidence capture)" == "$pid" ]]
kill -0 "$pid"
cp "$evidence-original.png" "$screenshots/original.png"
cp "$evidence-captioned.png" "$screenshots/captioned.png"
printf 'Verified paused 320×180 video capture and bilingual caption export (%s).\n' "$pid"
