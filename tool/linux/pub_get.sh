#!/usr/bin/env bash
# Flutter 3.47 fixes X11 resize crashes (flutter/flutter#187626). Its SDK
# packages need five different pins. Leave the shared lockfile as we found it.
set -euo pipefail
cd "$(dirname "$0")/../.."

delta=tool/linux/flutter-3.47.9.patch
if ! git apply --reverse --check "$delta" 2>/dev/null; then
  git apply "$delta"
  trap 'git apply --reverse "$delta"' EXIT
fi
flutter pub get --enforce-lockfile "$@"
