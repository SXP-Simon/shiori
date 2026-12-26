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

# The caller is installed only on the test simulator. It never enters the IPA.
caller_id=io.shiori.smoke.caller
caller=build/ios-smoke/LinkCaller.app
mkdir -p "$caller"
xcrun simctl bootstatus "$device" -b >build/ios-smoke/boot.log 2>&1 &
boot_pid=$!
flutter build ios --simulator --debug --no-pub --target=tool/ios/simulator_smoke.dart
xcrun --sdk iphonesimulator swiftc -parse-as-library -target "$(uname -m)-apple-ios15.0-simulator" \
  -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  tool/ios/simulator_link.swift -o "$caller/LinkCaller"
cat >"$caller/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleExecutable</key><string>LinkCaller</string>
  <key>CFBundleIdentifier</key><string>$caller_id</string>
  <key>CFBundleName</key><string>LinkCaller</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>MinimumOSVersion</key><string>15.0</string>
  <key>UIDeviceFamily</key><array><integer>1</integer></array>
  <key>UILaunchScreen</key><dict/>
</dict></plist>
PLIST
codesign --force --sign - "$caller"
wait "$boot_pid" || { tail -20 build/ios-smoke/boot.log; exit 1; }
xcrun simctl install "$device" "$caller"
xcrun simctl install "$device" build/ios/iphonesimulator/Runner.app
container=$(xcrun simctl get_app_container "$device" "$bundle_id" data)
evidence="$container/tmp/shiori-smoke"
screenshots=build/ios-smoke
mkdir -p "$screenshots"
rm -f "$screenshots"/{cold,warm,failed,original,captioned}.png

finish() {
  local status=$?
  if [[ $status -ne 0 ]]; then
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
      --predicate 'process == "LinkCaller" OR (process == "Runner" AND (eventMessage CONTAINS "Shiori" OR messageType == error OR messageType == fault))' \
      | tail -60 >&2 || true
  fi
  xcrun simctl terminate "$device" "$bundle_id" >/dev/null 2>&1 || true
  xcrun simctl uninstall "$device" "$caller_id" >/dev/null 2>&1 || true
}
trap finish EXIT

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
rm -f "$evidence"-{started,cold,warm,capture,capture-error,capture-stage,capture-request,fixture.mp4,original.png,captioned.png}{,.tmp}
xcrun swift tool/ios/simulator_fixture.swift "$evidence-fixture.mp4"

# Only the incoming URL may start the app in the cold test.
xcrun simctl launch "$device" "$caller_id" cold
pid=$(await_evidence cold)
[[ "$pid" =~ ^[0-9]+$ && "$pid" == "$(cat "$evidence-started")" ]]
kill -0 "$pid"
xcrun simctl io "$device" screenshot "$screenshots/cold.png"

xcrun simctl launch --terminate-running-process "$device" "$caller_id" warm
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
