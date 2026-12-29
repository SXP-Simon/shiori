"""Device acceptance checks that can also run on a host without an emulator."""

import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

if __package__:
    from . import offline_playback as playback
else:
    import offline_playback as playback


class PlayerAcceptanceTest(unittest.TestCase):
    pinned = f"  * Task{{abc A={playback.PACKAGE}/.MainActivity mode=pinned}}"
    frame = (40, [0] * 15 + [1] * 15 + [2] * 15)
    moving = (40, [0] * 9 + [1] * 15 + [2] * 15 + [0] * 6)

    def check_interruption(self, *frames, task=None):
        probe = Mock(spec=["start", "assert_held", "finish"])
        with (
            tempfile.TemporaryDirectory() as output,
            patch.object(playback, "_pip_stripes", side_effect=frames),
            patch.object(playback.time, "sleep"),
        ):
            playback._check_pip_interruption(
                Mock(return_value=b"sample"),
                Mock(return_value=self.pinned if task is None else task),
                Path(output),
                probe,
            )
        return probe

    def test_interruption_keeps_the_same_visible_frame_through_release(self):
        probe = self.check_interruption(self.frame, self.frame, self.frame)
        probe.start.assert_called_once_with()
        probe.assert_held.assert_called_once_with()
        probe.finish.assert_called_once_with()

    def test_black_or_disappearing_window_is_not_a_pause(self):
        for bad in (None, (65, self.frame[1]), (40, self.frame[1][5:])):
            with self.subTest(bad=bad), self.assertRaises(RuntimeError):
                self.check_interruption(self.frame, bad, self.frame)
        with self.assertRaises(RuntimeError):
            self.check_interruption(self.frame, self.frame, self.frame, task="mode=pinned")

    def test_motion_during_loss_or_after_release_fails(self):
        with self.assertRaisesRegex(RuntimeError, "held"):
            self.check_interruption(self.frame, self.moving, self.moving)
        with self.assertRaisesRegex(RuntimeError, "released"):
            self.check_interruption(self.frame, self.frame, self.moving)

    def test_one_pixel_rounding_and_unknown_edges_are_not_motion(self):
        shifted = (41, self.frame[1][1:-1] + [-1])
        self.assertEqual(playback._pip_changes(self.frame, shifted), 0)
        self.assertGreater(playback._pip_changes(self.frame, self.moving), 5)

    def test_inline_actions_use_enabled_semantics_from_shiori(self):
        xml = f"""<hierarchy>
          <node package="android" enabled="true" text="Take screenshot" bounds="[1,1][4,4]"/>
          <node package="{playback.PACKAGE}" enabled="false" text="Take screenshot"
                bounds="[10,20][30,40]"/>
          <node package="{playback.PACKAGE}" enabled="true"
                content-desc="More &amp; playback&#10;Take screenshot" bounds="[50,80][98,128]"/>
        </hierarchy>"""
        self.assertEqual(playback._bounds(xml, ["Take screenshot"]), (50, 80, 98, 128))
        self.assertIsNone(playback._bounds(xml, ["Screenshot"]))

    def test_confirm_mainland_accepts_current_and_legacy_source_labels(self):
        for label in ("添加追番动漫源", "添加聚合片源"):
            xml = f"""<hierarchy>
              <node package="{playback.PACKAGE}" enabled="true" text="使用此模式" bounds="[0,0][10,10]"/>
              <node package="{playback.PACKAGE}" enabled="true" text="{label}" bounds="[0,20][10,30]"/>
            </hierarchy>"""
            with self.subTest(label=label):
                calls = []

                def tap(stage, *labels, required=(), **kwargs):
                    calls.append((stage, labels, required))
                    if stage == "confirm-mainland":
                        self.assertIsNotNone(playback._bounds(xml, labels))
                        self.assertIsNotNone(playback._bounds(xml, required))
                    return 0.0

                with patch.object(playback, "_watch", return_value=5):
                    playback._check_bangumi(
                        Mock(), Mock(), tap, Path("."), "launch", discovery=True
                    )
                confirm = next(c for c in calls if c[0] == "confirm-mainland")
                self.assertEqual(confirm[2], ("添加追番动漫源", "添加聚合片源"))


if __name__ == "__main__":
    unittest.main()
