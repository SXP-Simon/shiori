#!/usr/bin/env bash
set -euo pipefail

project=$(cd "$(dirname "$0")/../.." && pwd)
cd "$project"

device=$(xcrun simctl list devices available -j | python3 -c '
import json
import sys

runtimes = json.load(sys.stdin)["devices"]
for runtime in sorted(runtimes, reverse=True):
    if ".iOS-" in runtime:
        for device in runtimes[runtime]:
            if device["deviceTypeIdentifier"].startswith("com.apple.CoreSimulator.SimDeviceType.iPhone-"):
                print(device["udid"])
                sys.exit()
sys.exit("No available iPhone Simulator")
')
bundle_id=io.shiori.nouveau.shiori

flutter build ios --simulator --debug --no-pub --target=tool/ios/simulator_smoke.dart
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build/ios/iphonesimulator/Runner.app
container=$(xcrun simctl get_app_container "$device" "$bundle_id" data)
evidence="$container/tmp/shiori-smoke"
screenshots=build/ios-smoke
mkdir -p "$screenshots"
rm -f "$screenshots"/{cold,warm,failed}.png

finish() {
  local status=$?
  if [[ $status -ne 0 ]]; then
    for event in started cold warm; do
      if [[ -s "$evidence-$event" ]]; then
        printf '%s PID: %s\n' "$event" "$(cat "$evidence-$event")" >&2
      fi
    done
    xcrun simctl io "$device" screenshot "$screenshots/failed.png" >&2 || true
    xcrun simctl spawn "$device" log show --last 2m --style compact \
      --predicate 'process == "Runner" AND eventMessage CONTAINS "Shiori iOS smoke"' >&2 || true
  fi
  xcrun simctl terminate "$device" "$bundle_id" >/dev/null 2>&1 || true
}
trap finish EXIT

await_route() {
  local event=$1
  for ((attempt = 0; attempt < 45; attempt++)); do
    if [[ -s "$evidence-$event" ]]; then
      cat "$evidence-$event"
      return
    fi
    sleep 1
  done
  printf 'Timed out waiting for the %s AniList route.\n' "$event" >&2
  return 1
}

xcrun simctl terminate "$device" "$bundle_id" >/dev/null 2>&1 || true
rm -f "$evidence"-{started,cold,warm}{,.tmp}

# Only the incoming URL may start the app in the cold test.
xcrun simctl openurl "$device" 'shiori://anilist/anime/1'
pid=$(await_route cold)
[[ "$pid" =~ ^[0-9]+$ && "$pid" == "$(cat "$evidence-started")" ]]
kill -0 "$pid"
xcrun simctl io "$device" screenshot "$screenshots/cold.png"

xcrun simctl openurl "$device" 'shiori://anilist/character/1'
[[ "$(await_route warm)" == "$pid" ]]
kill -0 "$pid"
xcrun simctl io "$device" screenshot "$screenshots/warm.png"
printf 'Verified the cold anime route and warm character route in the same process (%s).\n' "$pid"
