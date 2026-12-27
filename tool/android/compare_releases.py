"""Measure signed Shiori builds on one new, disposable Android emulator."""

import argparse
import csv
import hashlib
import io
import re
import subprocess
import time
from contextlib import suppress
from pathlib import Path
from statistics import median

PACKAGE = "io.shiori.nouveau.shiori"


def run(*args, **kwargs):
    return subprocess.check_output(args, text=True, timeout=300, **kwargs).strip()


def field(pattern, text):
    match = re.search(pattern, text)
    if match is None:
        raise ValueError(f"Missing {pattern!r} in {text[:600]!r}")
    return match.group(1)


def sample_home(adb, out, started, settle):
    """Sample only the discarded warmup, so measured cold starts are undisturbed."""
    from PIL import Image

    samples = []
    end = time.monotonic() + settle
    while True:
        png = subprocess.check_output((*adb, "exec-out", "screencap", "-p"), timeout=120)
        now = time.monotonic()
        with Image.open(io.BytesIO(png)) as frame:
            # Ignore changing status and navigation bars on the disposable AVD.
            w, h = frame.size
            body = frame.crop((0, h // 10, w, h * 94 // 100)).convert("RGB")
            digest = hashlib.sha256(body.tobytes()).hexdigest()
        samples.append((round((now - started) * 1000), digest))
        if now >= end:
            break
        time.sleep(min(0.25, end - now))
    with (out / "home-warmup.csv").open("w", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["since_start_command_ms", "body_rgb_sha256"])
        writer.writerows(samples)


def sample_launch(adb, out):
    """Collect untimed evidence of native splash, first frame and the home transition."""
    from PIL import Image

    out.mkdir()
    # Run separately after the measured rounds. Starting without -W allows
    # screencap to see the native bookmark before Flutter's first frame.
    run(*adb, "shell", "am", "force-stop", PACKAGE)
    started = time.monotonic()
    run(
        *adb,
        "shell",
        "am",
        "start",
        "-n",
        f"{PACKAGE}/.MainActivity",
        "-a",
        "android.intent.action.MAIN",
        "-c",
        "android.intent.category.LAUNCHER",
    )
    rows = []
    last = None
    for delay in (0.06, 0.16, 0.3, 0.5, 0.8, 1.1, 1.5, 2, 3, 4.5, 6):
        now = time.monotonic() - started
        if now > delay + 0.15 and rows:
            continue
        time.sleep(max(0, delay - now))
        png = subprocess.check_output((*adb, "exec-out", "screencap", "-p"), timeout=120)
        elapsed = round((time.monotonic() - started) * 1000)
        with Image.open(io.BytesIO(png)) as frame:
            w, h = frame.size
            body = frame.crop((0, h // 10, w, h * 9 // 10)).convert("RGB")
            digest = hashlib.sha256(body.tobytes()).hexdigest()
            colors = body.getcolors(maxcolors=w * h)
            count, rgb = max(colors)
        if digest != last:
            last = digest
            filename = f"frame-{elapsed:05}.png"
            (out / filename).write_bytes(png)
            rows.append((elapsed, filename, "#%02X%02X%02X" % rgb, count))
    with (out / "frames.csv").open("w", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["capture_finished_ms", "png", "dominant_body_rgb", "pixels"])
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("serial", help="Serial of a fresh emulator")
    parser.add_argument("abi", choices=["arm64-v8a", "x86_64", "armeabi-v7a"])
    parser.add_argument("output", type=Path)
    parser.add_argument("packages", type=Path, nargs="+", help="APKs in upgrade order")
    parser.add_argument("--rounds", type=int, default=7)
    parser.add_argument("--settle", type=int, default=6, help="Seconds after each start")
    parser.add_argument(
        "--playback",
        action="store_true",
        help="Test offline HLS on the final APK (fresh userdebug AVD)",
    )
    args = parser.parse_args()
    if not re.fullmatch(r"emulator-\d+", args.serial) or args.rounds < 1 or args.settle < 1:
        parser.error("Expected an emulator, a positive number of rounds and a positive settle time")
    adb = ("adb", "-s", args.serial)

    def shell(*cmd):
        return run(*adb, "shell", *cmd)

    if shell("getprop", "ro.kernel.qemu") != "1" or shell("getprop", "sys.boot_completed") != "1":
        parser.error("A booted emulator is required")
    if f"package:{PACKAGE}" in shell("pm", "list", "packages").splitlines():
        parser.error("Use a fresh emulator with no Shiori data")
    supported = shell("getprop", "ro.product.cpu.abilist")
    if args.abi not in supported.split(","):
        parser.error(f"Emulator reports {supported}, missing {args.abi}")
    args.output.mkdir(parents=True, exist_ok=False)
    print("Android", shell("getprop", "ro.build.fingerprint"), args.abi, flush=True)

    # Keep the disposable AVD awake and network activity out of the comparison.
    shell("settings", "put", "system", "screen_off_timeout", "1800000")
    shell("input", "keyevent", "KEYCODE_WAKEUP")
    shell("wm", "dismiss-keyguard")
    shell("cmd", "connectivity", "airplane-mode", "enable")
    shell("svc", "wifi", "disable")
    if shell("settings", "get", "global", "airplane_mode_on") != "1":
        raise RuntimeError("Could not put emulator in airplane mode")
    # A new Google APIs image still runs package setup and BOOT_COMPLETED
    # receivers after sys.boot_completed. Let this work drain before timing.
    shell("am", "wait-for-broadcast-idle")
    time.sleep(30)
    for number, apk in enumerate(args.packages, start=1):
        label = f"{number}-{apk.stem}"
        out = args.output / label
        out.mkdir()
        print("Installing", apk, apk.stat().st_size, "bytes", flush=True)
        # Each subsequent install must be accepted as an upgrade, without
        # clearing app data or bypassing Android's signature / version checks.
        result = run(*adb, "install", "-r", "--abi", args.abi, str(apk))
        if "Success" not in result:
            raise RuntimeError(result)
        info = shell("dumpsys", "package", PACKAGE)
        if field(r"primaryCpuAbi=(\S+)", info) != args.abi:
            raise RuntimeError("Unexpected installed ABI")
        path = field(r"package:(/data/app/[\w./+=~-]+/base\.apk)", shell("pm", "path", PACKAGE))
        storage = shell("du", "-ak", path.removesuffix("/base.apk"))
        (out / "storage-kib.txt").write_text(storage + "\n")
        print(storage, flush=True)
        rows = []
        for index in range(args.rounds + 1):
            started = time.monotonic()
            start = shell(
                "am",
                "start",
                "-W",
                "-S",
                "-n",
                f"{PACKAGE}/.MainActivity",
                "-a",
                "android.intent.action.MAIN",
                "-c",
                "android.intent.category.LAUNCHER",
            )
            (out / f"start-{index}.txt").write_text(start + "\n")
            if (
                "Status: ok" not in start
                or "LaunchState: COLD" not in start
                or f"Activity: {PACKAGE}/" not in start
            ):
                with suppress(subprocess.SubprocessError):
                    crash = shell("logcat", "-d", "-b", "crash")
                    (out / "crash.txt").write_text(crash + "\n")
                    data = subprocess.check_output((*adb, "logcat", "-d", "-t", "2000"), timeout=30)
                    (out / "startup.txt").write_bytes(data)
                raise RuntimeError(start)
            if args.playback and index == 0:
                sample_home(adb, out, started, args.settle)
            else:
                time.sleep(args.settle)
            pss = shell("dumpsys", "meminfo", PACKAGE)
            (out / f"memory-{index}.txt").write_text(pss + "\n")
            row = (
                index,
                int(field(r"TotalTime:\s*(\d+)", start)),
                int(field(r"(?m)^\s*TOTAL(?: PSS:)?\s+(\d+)", pss)),
            )
            print(*row, flush=True)
            rows.append(row)
            if index in (0, args.rounds):
                data = subprocess.check_output((*adb, "exec-out", "screencap", "-p"), timeout=120)
                (out / f"home-{index}.png").write_bytes(data)
        with (out / "cold.csv").open("w", newline="") as stream:
            writer = csv.writer(stream)
            writer.writerow(["round_0_is_warmup", "total_time_ms", "pss_kib"])
            writer.writerows(rows)
        _, times, memory = zip(*rows[1:])
        print(label, "medians", median(times), "ms", median(memory), "KiB", flush=True)

    if args.playback:
        from offline_playback import check_playback

        sample_launch(adb, args.output / "launch")
        check_playback(args.serial, args.output / "playback")


if __name__ == "__main__":
    main()
