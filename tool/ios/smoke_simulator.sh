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

flutter build ios --simulator --debug --no-pub
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build/ios/iphonesimulator/Runner.app
trap 'xcrun simctl terminate "$device" "$bundle_id" >/dev/null 2>&1 || true' EXIT
xcrun simctl openurl "$device" 'shiori://anilist/anime/1'
launch=$(xcrun simctl launch "$device" "$bundle_id")
pid=${launch##*: }
if [[ ! "$pid" =~ ^[0-9]+$ ]]; then
  printf 'Unexpected simulator launch result: %s\n' "$launch" >&2
  exit 1
fi
xcrun simctl openurl "$device" 'shiori://anilist/character/1'
sleep 5
kill -0 "$pid"
mkdir -p build/ios-smoke
xcrun simctl io "$device" screenshot build/ios-smoke/linked.png
printf 'Simulator app is running after cold and warm URLs (%s).\n' "$pid"
