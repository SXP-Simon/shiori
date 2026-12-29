"""Temporary, silent audio-focus owner for an isolated Android SDK emulator.

Use `with temporary_probe(adb, shell, output) as probe:` around playback.
Call start() to interrupt playback, assert_held() after each observation, and
finish() to return via Back. Repeat as needed. The only valid session log is
request=1 followed by release=1 on exit. Even a transient loss followed by a
gain fails. adb(*args) returns bytes and shell(command) returns stripped text.
"""

import os
import re
import secrets
import subprocess
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

PACKAGE = "test.shiori.focusprobe"
SOURCE = Path(__file__).resolve().parent


def _build(work: Path, version: str) -> Path:
    """Build and verify locally with SDK build-tools and a throwaway debug key."""
    sdk = Path(os.environ.get("ANDROID_HOME") or os.environ["ANDROID_SDK_ROOT"])
    java = Path(os.environ["JAVA_HOME"]) / "bin"
    tools = max(
        (p for p in (sdk / "build-tools").iterdir() if re.fullmatch(r"\d+\.\d+\.\d+", p.name)),
        key=lambda p: tuple(map(int, p.name.split("."))),
    )
    platform = max(
        (p for p in (sdk / "platforms").glob("android-*/android.jar")
         if p.parent.name[8:].isdigit()),
        key=lambda p: int(p.parent.name[8:]),
    )

    def run(*cmd):
        subprocess.run(cmd, cwd=work, check=True, timeout=90, stdout=subprocess.DEVNULL)

    run(java / "javac", "--release", "8", "-cp", platform, "-d", ".", SOURCE / "FocusProbe.java")
    run(tools / "d8", "--min-api", "26", "--lib", platform, "--output", ".", *work.rglob("*.class"))
    run(tools / "aapt", "package", "-I", platform, "-M", SOURCE / "AndroidManifest.xml",
        "--version-code", "1", "--version-name", version, "-F", "raw.apk")
    run(tools / "aapt", "add", "raw.apk", "classes.dex")
    run(tools / "zipalign", "4", "raw.apk", "aligned.apk")
    run(java / "keytool", "-genkeypair", "-keystore", "debug.p12", "-storepass", "android",
        "-alias", "debug", "-keyalg", "RSA", "-keysize", "2048", "-validity", "2",
        "-dname", "CN=Android Debug", "-noprompt")
    run(tools / "apksigner", "sign", "--ks", "debug.p12", "--ks-pass", "pass:android",
        "--out", "probe.apk", "aligned.apk")
    run(tools / "apksigner", "verify", "probe.apk")
    return work / "probe.apk"


class _Probe:
    def __init__(self, shell, output):
        self.shell = shell
        self.log = output / "focus-probe.log"
        self.session = None

    def _check(self, *, releasing=False, timeout=0):
        if not self.session:
            raise RuntimeError("No active focus probe")
        expected = ["request=1", "release=1"] if releasing else ["request=1"]
        deadline = time.monotonic() + timeout
        while True:
            # API 30 uses mResumedActivity, newer releases use topResumedActivity.
            resumed = re.search(
                rf"(?im)^\s*(?:m|top)?resumedactivity[:=].*\bu0 {re.escape(PACKAGE)}/\.FocusProbe\b",
                self.shell("dumpsys activity activities"),
            )
            raw = self.shell("logcat -b main -d -v raw -s ShioriFocusProbe:I")
            events = re.findall(rf"(?m)^{self.session} ((?:request|change|release)=-?\d+)$", raw)
            if events[:len(self.seen)] != self.seen:
                raise RuntimeError("Focus probe log was truncated")
            if events != self.seen:
                with self.log.open("a", encoding="utf-8") as log:
                    for event in events[len(self.seen):]:
                        print(self.session, event, file=log)
                self.seen = events
            if events != expected[:len(events)]:
                raise RuntimeError(f"Unexpected audio focus events: {events}")
            if events == expected and bool(resumed) != releasing:
                return
            if time.monotonic() >= deadline:
                raise RuntimeError(f"Focus probe foreground={bool(resumed)}, events={events}")
            time.sleep(0.2)

    def start(self):
        if self.session:
            raise RuntimeError("Focus probe already active")
        self.session = secrets.token_hex(8)
        self.seen = []
        self.shell(f"am start --user 0 -n {PACKAGE}/.FocusProbe --es session {self.session}")
        self._check(timeout=10)

    def assert_held(self):
        self._check()

    def finish(self):
        self.assert_held()
        self.shell("input keyevent KEYCODE_BACK")
        self._check(releasing=True, timeout=10)
        self.session = None


@contextmanager
def temporary_probe(adb, shell, output: Path):
    """Install only on a clean emulator. Never replace an existing package."""
    if shell("getprop ro.kernel.qemu") != "1" or shell("am get-current-user") != "0":
        raise RuntimeError("Focus probe requires an SDK emulator running as user 0")
    packages = shell(f"pm list packages -u --user 0 {PACKAGE}").splitlines()
    if f"package:{PACKAGE}" in packages:
        raise RuntimeError(f"Refusing to replace {PACKAGE}")
    output.mkdir(parents=True, exist_ok=True)
    version = secrets.token_hex(12)
    installed = False
    try:
        with tempfile.TemporaryDirectory(prefix="shiori-focus-") as tmp:
            apk = _build(Path(tmp), version)
            result = adb("install", "-R", "-t", "--user", "0", str(apk))
            if b"Success" not in result.splitlines():
                raise RuntimeError("Focus probe installation failed")
            installed = True
        probe = _Probe(shell, output)
        yield probe
        if probe.session:
            probe.finish()
    finally:
        # An install timeout may still have installed the APK. Check this
        # build's unique version before removing anything, even after success.
        info = shell(f"dumpsys package {PACKAGE}")
        if re.search(rf"(?m)^\s*versionName={version}\s*$", info):
            if b"Success" not in adb("uninstall", PACKAGE).splitlines():
                raise RuntimeError("Focus probe removal failed")
        elif installed:
            raise RuntimeError("Cannot verify focus probe ownership; skipping removal")
