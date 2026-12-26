# Shiori Apple player sources

Shiori’s iOS and macOS releases use dynamically linked frameworks from the [media-kit Darwin v0.6.0 release](https://github.com/media-kit/libmpv-darwin-build/releases/tag/v0.6.0). Both platforms use the universal `video-default` flavor. It contains mpv 0.36.0 built with LGPL options and FFmpeg 6.0 built with `--enable-version3` under LGPL 3 or later. The FFmpeg distribution also includes code from the Independent JPEG Group. See [PLAYER-LICENSES.txt](PLAYER-LICENSES.txt) (`Shiori-PLAYER-LICENSES.txt` on iOS and `Contents/Resources/PLAYER-LICENSES.txt` on macOS) for the license texts and copyright notices.

The matching `Shiori-<tag>-apple-player-sources.zip` release asset contains the build tree at commit `4286f5557bdccc0747030e3c376ce5cd160a96a0`, including the patches applied by the original publisher, the SHA-256-verified sources in `build/intermediate/downloads`, and the FreeType Meson dependency archives and build patches in `meson-packagecache`. The [Shiori release](https://github.com/SXP-Simon/shiori/releases) for the same tag also provides the application source.

| Platform | Upstream archive | SHA-256 |
| --- | --- | --- |
| iOS | `libmpv-xcframeworks_v0.6.0_ios-universal-video-default.tar.gz` | `a95bc18508af26136b8a408341c05b5585d644ec013f00ac07db09d2e28d36ae` |
| macOS | `libmpv-xcframeworks_v0.6.0_macos-universal-video-default.tar.gz` | `84d2ad98e046e82c6dc34d8547d76c2afeaee89c0f53032773be8985c95536d6` |

## Rebuild or replace the player

1. Extract the matching player sources ZIP and enter its `libmpv-darwin-build` directory on a Mac with Xcode. The upstream tool versions, SDK paths and setup are in `.tool-versions`, `cross-files/`, `.github/workflows/ci.yaml` and the upstream README. The reference release used Xcode 14.3.1. Newer Xcode SDKs may require updates to the upstream build recipes.
2. To use the included FreeType dependencies, insert these two commands after `cd ${SRC_DIR}` in `scripts/freetype/build.sh`. The upstream recipe invokes Meson from the temporary source directory.

   ```sh
   mkdir -p subprojects/packagecache
   cp "${PROJECT_DIR}/meson-packagecache/"* subprojects/packagecache/
   ```

3. Apply any changes you want to the player through the upstream `patches/` and build recipes. Keep its downloadable source archives intact. Reset the download directory timestamp after extraction to prevent Make from fetching the archived inputs again, then select the platform target.

   ```sh
   touch build/intermediate/downloads
   make VERSION=v0.6.0 build/output/libmpv-xcframeworks_v0.6.0_ios-universal-video-default.tar.gz
   make VERSION=v0.6.0 build/output/libmpv-xcframeworks_v0.6.0_macos-universal-video-default.tar.gz
   ```

4. For iOS, unpack the unsigned IPA, then replace the existing player frameworks under `Payload/Runner.app/Frameworks/` with the `ios-arm64` framework directories from the new XCFrameworks. Keep the framework names, bundle structure and architecture compatible. Zip from the directory containing `Payload`, then self-sign and install the modified IPA. Follow `docs/ios.zh-CN.md` in the source for your [Shiori release](https://github.com/SXP-Simon/shiori/releases). The signer needs to sign the replaced frameworks as well as the app. For macOS, replace the matching framework directories under `Shiori.app/Contents/Frameworks/`, sign the replacement code, then re-sign the modified application. For local use on your own Mac, `codesign --force --deep --sign - Shiori.app` applies an ad hoc signature. Signing and installation remain subject to the platform’s normal requirements.

You may modify or replace the LGPL components for your own use, and reverse engineer the application to debug those modifications as permitted by the applicable licenses.
