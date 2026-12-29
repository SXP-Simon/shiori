"""Device-free checks for the emulator-only focus probe protocol."""

import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

if __package__:
    from . import focus_probe
else:
    import focus_probe


class ProbeTest(unittest.TestCase):
    def setUp(self):
        output = tempfile.TemporaryDirectory()
        self.addCleanup(output.cleanup)
        self.output = Path(output.name)
        build = patch.object(focus_probe, "_build", lambda work, version: work / version)
        build.start()
        self.addCleanup(build.stop)
        self.package = focus_probe.PACKAGE
        self.qemu, self.user = "1", "0"
        self.version = None
        self.field = "mResumedActivity:"
        self.grant, self.release = "request=1", "release=1"
        self.install_timeout = False
        self.calls = []

    def adb(self, action, *args):
        self.calls.append(action)
        if action == "install":
            self.assertEqual(args[:-1], ("-R", "-t", "--user", "0"))
            self.version = Path(args[-1]).name
            if self.install_timeout:
                raise TimeoutError
        else:
            self.assertEqual((action, *args), ("uninstall", self.package))
            self.version = None
        return b"Success\n"

    def shell(self, cmd):
        if cmd.startswith("am start "):
            self.session = cmd.split()[-1]
            self.foreground = True
            self.events = [self.grant] if self.grant else []
            return ""
        if cmd == "input keyevent KEYCODE_BACK":
            self.assertTrue(self.foreground)
            self.foreground = False
            self.events.append(self.release)
            return ""
        if cmd.startswith("logcat "):
            return "unrelated\nstale request=1\n" + "\n".join(
                f"{self.session} {e}" for e in self.events
            )
        if cmd == "dumpsys activity activities":
            if self.foreground:
                return f"  {self.field} ActivityRecord{{abc u0 {self.package}/.FocusProbe t7}}"
            return ""
        if cmd == f"pm list packages -u --user 0 {self.package}":
            return f"package:{self.package}" if self.version else ""
        return {
            "getprop ro.kernel.qemu": self.qemu,
            "am get-current-user": self.user,
            f"dumpsys package {self.package}": f"    versionName={self.version}",
        }[cmd]

    def probe(self):
        return focus_probe.temporary_probe(self.adb, self.shell, self.output)

    def test_repeated_sessions_and_automatic_release(self):
        with self.probe() as probe:
            probe.start()
            probe.assert_held()
            probe.finish()
            self.field = "topResumedActivity="
            probe.start()
        self.assertEqual(self.calls, ["install", "uninstall"])
        log = self.output / "focus-probe.log"
        self.assertEqual(list(self.output.iterdir()), [log])
        events = [line.split()[1] for line in log.read_text().splitlines()]
        self.assertEqual(events, ["request=1", "release=1"] * 2)

    def test_loss_duck_regain_and_premature_release_never_pass(self):
        for change in ("change=-1", "change=-2", "change=-3", "release=1"):
            with self.subTest(change=change), self.assertRaisesRegex(RuntimeError, "events"):
                with self.probe() as probe:
                    probe.start()
                    self.events.extend([change, "change=1"])
                    probe.assert_held()
            self.assertIsNone(self.version)

    def test_a_stale_grant_is_not_enough(self):
        with self.assertRaisesRegex(RuntimeError, "foreground=False"), self.probe() as probe:
            probe.start()
            self.foreground = False
            probe.finish()
        with self.assertRaisesRegex(RuntimeError, "truncated"), self.probe() as probe:
            probe.start()
            self.events.clear()
            probe.assert_held()

    def test_failed_or_missing_grant_and_failed_release(self):
        for self.grant, self.release in [("request=0", "release=1"), ("request=1", "release=0")]:
            with self.assertRaisesRegex(RuntimeError, "events"), self.probe() as probe:
                probe.start()
                probe.finish()
        self.grant = None
        with self.assertRaisesRegex(RuntimeError, "events"), self.probe() as probe:
            with patch.object(focus_probe.time, "monotonic", side_effect=[0, 11]):
                probe.start()
        self.assertIsNone(self.version)

    def test_only_a_clean_emulator_primary_user_is_eligible(self):
        devices = [("0", "0", None), ("1", "10", None), ("1", "0", "old")]
        for self.qemu, self.user, self.version in devices:
            with self.assertRaises(RuntimeError), self.probe():
                self.fail("Should not run on this device")
        self.assertEqual(self.calls, [])

    def test_cleanup_only_removes_our_build_even_on_timeout(self):
        self.install_timeout = True
        with self.assertRaises(TimeoutError), self.probe():
            self.fail("Should not run after timeout")
        self.assertIsNone(self.version)
        self.install_timeout = False
        with self.assertRaisesRegex(RuntimeError, "ownership"), self.probe():
            self.version = "other"
        self.assertEqual(self.version, "other")


if __name__ == "__main__":
    unittest.main()
