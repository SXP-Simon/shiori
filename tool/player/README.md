# Native player smoke test

The desktop test and the iOS Simulator test both use a silent H.264 color pattern. The player must present a frame, show an English and Chinese cue, pause, and export two 320 × 180 PNGs. The checks compare the color bars, opacity, image dimensions and caption pixels, then turn subtitles off, resume playback and seek. Android uses the separate offline playback matrix in [the Android guide](../android/README.md).

Resolve dependencies with `tool/linux/pub_get.sh` on Linux using Flutter 3.47.9, or `flutter pub get --enforce-lockfile` on the other platforms using Flutter 3.44.8. Run `tool/player/desktop_smoke.sh` on Linux x64 (with Xvfb and D-Bus) or macOS. On Windows x64, run `pwsh -File tool/player/desktop_smoke.ps1`. The screenshots are written to `build/player-smoke/`. On a Mac with an iOS simulator installed, `tool/ios/smoke_simulator.sh` also tests cold and warm deep links.

These checks use a separate debug entry point. The 2.6 KB test fixture is outside Flutter’s asset list. To regenerate it using FFmpeg with libx264, run the following command from the repository root.

```sh
ffmpeg -nostdin -f lavfi \
  -i 'color=c=0xD21E1E:s=320x180:r=4:d=8,drawbox=x=106:y=0:w=107:h=180:color=0x1ED21E:t=fill,drawbox=x=213:y=0:w=107:h=180:color=0x1E1ED2:t=fill' \
  -an -c:v libx264 -profile:v baseline -pix_fmt yuv420p -g 8 -crf 15 -threads 1 \
  -fflags +bitexact -flags:v +bitexact -map_metadata -1 -bsf:v filter_units=remove_types=6 \
  tool/player/color-bars.mp4
```
