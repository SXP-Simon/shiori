"""Isolated instrumentation for disposable release-mode emulators without release keys."""

import sys
from pathlib import Path


def edit(file, *edits):
    path = Path(file)
    source = path.read_text()
    for before, after in edits:
        assert source.count(before) == 1, before
        source = source.replace(before, after)
    path.write_text(source)


def native():
    hashes = (
        (
            "74340ba30c7bca3bb3b4fb5b6dedff25a4d68cb16f122d066041d8c1e3deb9e2",
            "677106a8a2f9ec95f22a979559694608e3d4f2f8bf0fb1099ffc6c94789662e1",
        ),
        (
            "16404ebe8c02a9982326fc6e083302efa1f8727456f1564e4b1914f2e0b7484f",
            "caf33cf4053b403031b76f50428b743c039ffd419b5220141d966a2bc5962673",
        ),
        (
            "5142c2f2be6742b85a2d67a1f56c874e0118df664350cff82fb5bcb4b6d2c917",
            "4dd1b67dced5493a2361b2cadb7502bcd6821341a49a8e6ddecc3986fc523bca",
        ),
        (
            "c851768d1fefa117eca9c68e2e23354e53e0ea15053c2962b5e8b135af20684a",
            "db12fce03a197141b4f2aae5342359f6061d9b70ee88731c9c06bb6c40194d46",
        ),
    )
    edit(
        "tool/android/build_mpv.py",
        *hashes[:2],
        (
            '        apply(cache / "egl.diff")',
            '        apply(cache / "egl.diff")\n        apply(Path(__file__).resolve().with_name("hls-preroll.patch"))',
        ),
    )
    edit("tool/android/pack_libraries.dart", *hashes)


def app():
    edit(
        "lib/ui/screens/theater_screen.dart",
        (
            "    _player = Player();",
            """    final verbose = widget.watchUrl.contains('test-verbose');
    _player = Player(configuration: PlayerConfiguration(
      logLevel: verbose ? MPVLogLevel.v : MPVLogLevel.error,
    ));
    print('PROBE start verbose=$verbose');
    _player.stream.log.listen((message) {
      if (RegExp(r'playback|seek|buffer|start|eof|pause|cache|timestamp|PTS|underrun|drain', caseSensitive: false).hasMatch(message.text)) {
        print('PROBE ${message.prefix} ${message.text.trim()}');
      }
    });
    _player.stream.buffering.listen((value) => print('PROBE buffering=$value'));
    _player.stream.playing.listen((value) => print('PROBE playing=$value'));""",
        ),
        (
            "    await _player.open(Media(task.localPlaylistPath), play: true);",
            """    print('PROBE opening ${task.audio}');
    final started = Stopwatch()..start();
    for (final t in [1500, 3000, 5000, 8000, 12000, 16000]) {
      Future.delayed(Duration(milliseconds: t), () async {
        if (!mounted) return;
        final backend = _player.platform as NativePlayer;
        final values = <String, String>{};
        for (final key in [
          'pause','paused-for-cache','seeking','idle-active','core-idle',
          'time-pos','playback-time','audio-pts','video-pts','cache-buffering-state',
          'demuxer-cache-time','demuxer-cache-duration','avsync','current-ao',
          'current-vo','hwdec-current','audio-delay','decoder-frame-drop-count',
          'eof-reached','aid','vid','sid','vo-configured','duration','stream-pos',
          'demuxer-cache-idle','playback-abort','speed','osd-sym-cc',
        ]) {
          if (!mounted) return;
          values[key] = await backend.getProperty(key);
        }
        print('PROBE ${task.audio} ${started.elapsedMilliseconds}ms $values');
      });
    }
    await _player.open(Media(task.localPlaylistPath), play: true);""",
        ),
    )


def device():
    edit(
        "tool/android/offline_playback.py",
        (" - start < 75:", " - start < 19:"),
        (
            'token = "shiori-test-" + secrets.token_hex(6)',
            """token = ("shiori-test-verbose" if int(output.name) % 2 else "shiori-test-") + secrets.token_hex(6)""",
        ),
        (
            "            # Use the same release UI,",
            "            return\n            # Use the same release UI,",
        ),
    )
    edit(
        "tool/android/compare_releases.py",
        (
            """        from offline_playback import check_playback

        check_playback(args.serial, args.output / "playback")""",
            """        import offline_playback as test
        clips = test.CLIPS[:2]
        failures = []
        for trial in range(20):
            print(f"Trial {trial}", flush=True)
            test.CLIPS = clips if trial < 10 else clips[:1]
            try:
                test.check_playback(args.serial, args.output / "probe" / str(trial))
            except RuntimeError as e:
                print(f"Trial {trial} failed: {e}", flush=True)
                failures.append(trial)
                if "motion or progress check" not in str(e):
                    raise
        if failures:
            raise RuntimeError(f"Motion/progress failures in {failures}")""",
        ),
    )


if __name__ == "__main__":
    {"app": app, "device": device, "native": native}[sys.argv[1]]()
