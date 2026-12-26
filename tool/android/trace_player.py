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
    {"app": app, "device": device}[sys.argv[1]]()
