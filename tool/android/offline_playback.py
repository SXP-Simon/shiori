"""Optional final step of compare_releases.py on its fresh, offline SDK emulator."""

import io
import json
import re
import secrets
import shutil
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET
from collections import Counter, defaultdict
from contextlib import ExitStack, suppress
from pathlib import Path
from typing import NamedTuple

from PIL import Image, ImageChops, ImageOps

if __package__:
    from .focus_probe import temporary_probe
else:
    from focus_probe import temporary_probe

SUBTITLE = "Shiori · 字幕 · テスト"
PACKAGE = "io.shiori.nouveau.shiori"
DATA = f"/data/user/0/{PACKAGE}"
PREFS = f"{DATA}/shared_prefs/FlutterSharedPreferences.xml"


class Clip(NamedTuple):
    name: str
    encoder: str
    seconds: int
    cmy: bool = False
    audio: str = "sub"

    @property
    def hls(self):
        return self.name in ("H264", "HEVC")

    def slug(self, token):
        # Sub and Dub are the two offline variants of one episode.
        return token if self.hls else f"{token}-{self.name}"


CLIPS = (
    Clip("H264", "libx264 -sc_threshold 0", 24),
    Clip(
        "HEVC",
        "libx265 -preset ultrafast -x265-params "
        "pools=none:frame-threads=1:log-level=error:scenecut=0:open-gop=0",
        36,
        cmy=True,
        audio="dub",
    ),
    Clip("VP9", "libvpx-vp9 -deadline realtime -cpu-used 6", 16),
    # Leave time for screenshots, the Home transition and the focus probe.
    # A clip reaching EOF must not stand in for an interruption pause.
    Clip("AV1", "libaom-av1 -usage realtime -cpu-used 8", 90, cmy=True),
)


def _record(folder, slug, remote, clip):
    # Alternating RGB and CMY avoids counting the previous texture during a switch.
    folder.mkdir()
    a, b, c = ("cyan", "magenta", "yellow") if clip.cmy else ("red", "0x00ff00", "blue")
    pattern = (
        f"color={c}:s=288x162:r=10,"
        f"drawbox=x=0:y=0:w=96:h=162:color={a}:t=fill,"
        f"drawbox=x=96:y=0:w=96:h=162:color={b}:t=fill,scroll=h=0.013"
    )
    audio = "-f lavfi -i anullsrc=r=44100:cl=mono" if clip.hls else ""
    filename = "index.m3u8" if clip.hls else "video.webm"
    options = "-c:a aac -b:a 32k -f hls -hls_time 4 -hls_playlist_type vod" if clip.hls else ""
    if clip.audio == "dub":
        options += " -hls_segment_type fmp4"
    command = (
        f"ffmpeg -nostdin -v error -f lavfi -i {pattern} {audio} -t {clip.seconds} "
        f"-c:v {clip.encoder} -threads 1 -g 40 -pix_fmt yuv420p {options} {filename}"
    )
    subprocess.run(command.split(), cwd=folder, check=True, timeout=60)
    minutes, seconds = divmod(clip.seconds, 60)
    (folder / "en.vtt").write_text(
        f"WEBVTT\n\n00:00:00.500 --> 00:{minutes:02d}:{seconds:02d}.000\n{SUBTITLE}\n",
        encoding="utf-8",
    )
    count = (folder / filename).read_text().count("#EXTINF:") if clip.hls else 1
    return {
        "id": f"{slug}|1|{clip.audio}",
        "animeSlug": slug,
        "enTitle": clip.name,
        "jpTitle": clip.name,
        "episodeNumber": 1,
        "watchUrl": f"https://example.invalid/{slug}/1",
        "audio": clip.audio,
        "status": "completed",
        "progress": 1,
        # Keep the three directly opened rows visible on the small emulator.
        "updatedAtMs": {"H264": 4, "VP9": 3, "AV1": 2, "HEVC": 1}[clip.name],
        "totalSegments": count,
        "downloadedSegments": count,
        "bytesDownloaded": sum(p.stat().st_size for p in folder.iterdir()),
        "localDirPath": remote,
        "localPlaylistPath": f"{remote}/{filename}",
        "subtitles": [{"label": "English", "lang": "en", "localPath": f"{remote}/en.vtt"}],
    }


def _fixture(folder, token, remote, *, bangumi=False, force_light=False):
    tasks = [_record(folder / c.name, c.slug(token), f"{remote}/{c.name}", c) for c in CLIPS]
    if bangumi:
        # Reuse our generated color bars, never a copy of an actual show.
        # Slot zero is a source-only episode with no remote collection ID.
        shutil.copytree(folder / "H264", folder / "bgm")
        tasks.append(
            {
                **next(task for task in tasks if task["enTitle"] == "H264"),
                "id": "bgm:400602|1|sub",
                "animeSlug": "bgm:400602",
                "enTitle": "葬送的芙莉莲",
                "jpTitle": "葬送のフリーレン",
                "watchUrl": "shiori://bangumi/subject/400602/episode/0?number=1",
                "updatedAtMs": 0,
                "localDirPath": f"{remote}/bgm",
                "localPlaylistPath": f"{remote}/bgm/index.m3u8",
                "subtitles": [
                    {
                        "label": "English",
                        "lang": "en",
                        "localPath": f"{remote}/bgm/en.vtt",
                    }
                ],
            }
        )
    prefs = ET.Element("map")
    ET.SubElement(prefs, "string", name="flutter.shiori_downloads_v1").text = json.dumps(tasks)
    if force_light:
        ET.SubElement(prefs, "long", name="flutter.shiori_theme_mode_index_v1", value="1")
    ET.ElementTree(prefs).write(folder / "task.xml", encoding="utf-8", xml_declaration=True)


def _bounds(xml, labels):
    # Flutter may expose the label on a text child or its clickable parent.
    try:
        root = ET.fromstring(xml)
    except ET.ParseError:
        return None
    for node in root.iter("node"):
        if node.get("package") != PACKAGE or node.get("enabled") != "true":
            continue
        text = node.get("text", "") + "\n" + node.get("content-desc", "")
        if any(line.strip() in labels for line in text.splitlines()):
            bounds = re.findall(r"-?\d+", node.get("bounds", ""))
            if len(bounds) != 4:
                continue
            left, top, right, bottom = map(int, bounds)
            if right > left >= 0 and bottom > top >= 0:
                return left, top, right, bottom
    return None


def _check_subtitle(xml, screenshot):
    # Require the exact external VTT cue and white text on its dark background.
    # The H.264 test pattern itself contains only red, green and blue.
    bounds = _bounds(xml, (SUBTITLE,))
    with Image.open(screenshot) as frame:
        if not bounds or bounds[2] > frame.width or bounds[3] > frame.height:
            raise RuntimeError("Missing visible WebVTT cue in the theater")
        levels = frame.crop(bounds).convert("L").histogram()
    area = sum(levels)
    if sum(levels[:90]) < area // 2 or sum(levels[220:]) < max(8, area // 200):
        raise RuntimeError("Missing subtitle pixels in H264/progress.png")
    print("Offline WebVTT", SUBTITLE, bounds, flush=True)


def _stripes(png, cmy):
    """Find wide color bars and vote per column, ignoring dim controls and subtitles."""
    with Image.open(io.BytesIO(png)) as image:
        width, height = image.size
        sample = image.convert("RGB").resize((72, 72))
        pixels = (ImageOps.invert(sample) if cmy else sample).load()
    rows = {}
    for y in range(72):
        row = []
        for x in range(72):
            rgb = pixels[x, y]
            _, middle, high = sorted(rgb)
            row.append(rgb.index(high) if high >= 110 and high - middle >= 70 else -1)
        if min(row.count(c) for c in range(3)) >= 6:
            rows[y] = row
    if len(rows) >= 4:
        bars = [max(set(col), key=col.count) for col in zip(*rows.values())]
        return bars, width, int((list(rows)[len(rows) // 2] + 0.5) * height / 72)
    return None, width, None


def _watch(adb, shell, output, clip, slug, start, minimum):
    output.mkdir()
    first = None
    stats = {}
    while time.monotonic() - start < 75:
        png = adb("exec-out", "screencap", "-p")
        # Host-side upper bound from the tap through polling and screenshot transfer.
        elapsed = round((time.monotonic() - start) * 1000)
        bars, width, y = _stripes(png, clip.cmy)
        if bars and first is None:
            first = bars
            stats["first_detected_ms"] = elapsed
            (output / "first.png").write_bytes(png)
        elif bars and "motion_ms" not in stats and elapsed - stats["first_detected_ms"] >= 500:
            changes = sum(a != b and min(a, b) >= 0 for a, b in zip(first, bars))
            if changes >= 10:
                stats["motion_ms"] = elapsed
                stats["changed_columns"] = changes
                (output / "motion.png").write_bytes(png)

        # TheaterScreen periodically commits a checkpoint through LocalShelfStore.
        if elapsed >= 4000:
            try:
                prefs = ET.fromstring(shell(f"cat {PREFS}"))
                raw = prefs.findtext("string[@name='flutter.shiori_progress_v1']", "{}")
                entry = json.loads(raw).get(slug, {})
                stats["audio"] = entry.get("audio")
                stats["checkpoint_ms"] = entry.get("updatedAtMs", 0)
                stats["position_seconds"] = entry.get("positionSeconds", 0)
                stats["duration_seconds"] = entry.get("durationSeconds", 0)
            except (ET.ParseError, subprocess.CalledProcessError):
                # Android atomically replaces the preferences file while writing.
                pass
        (output / "result.json").write_text(json.dumps(stats, indent=2) + "\n")
        if (
            "motion_ms" in stats
            and bars
            and stats.get("audio") == clip.audio
            and stats["position_seconds"] > minimum
            and abs(stats["duration_seconds"] - clip.seconds) <= 1
        ):
            if clip.audio == "dub":
                # Exercise the actual horizontal seek gesture inside the video.
                # Progress saves run every 5 s. A stale read before the swipe
                # can exaggerate the jump, so also compare device timestamps.
                if stats["checkpoint_ms"] <= 0:
                    raise RuntimeError("Missing watch progress timestamp")
                if "swipe_ms" not in stats:
                    (output / "before-swipe.png").write_bytes(png)
                    stats["swipe_ms"] = elapsed
                    stats["swipe_checkpoint_ms"] = stats["checkpoint_ms"]
                    stats["swipe_from_seconds"] = stats["position_seconds"]
                    # Half the screen seeks ~12 s in this 36 s sample. Leave
                    # time for another checkpoint and the settings check.
                    shell(f"input swipe {width // 8} {y} {width * 5 // 8} {y} 600")
                    continue
                jump = stats["position_seconds"] - stats["swipe_from_seconds"]
                delta = stats["checkpoint_ms"] - stats["swipe_checkpoint_ms"]
                if delta <= 0 or 1000 * jump <= max(delta, elapsed - stats["swipe_ms"]) + 2000:
                    continue
                stats["swipe_check_ms"] = elapsed
                (output / "result.json").write_text(json.dumps(stats, indent=2) + "\n")
            (output / "progress.png").write_bytes(png)
            print("Offline video", clip.name, stats, flush=True)
            return stats["position_seconds"]
        time.sleep(0.4)
    raise RuntimeError(f"{clip.name} motion or progress check failed: {stats}")


def _check_exports(original, captioned):
    """Compare saved PNGs, independent of the density and letterboxing of the AVD."""
    with Image.open(original) as raw, Image.open(captioned) as cc:
        if (
            raw.format != "PNG"
            or cc.format != "PNG"
            or raw.size != (288, 162)
            or cc.size != raw.size
        ):
            raise RuntimeError("The screenshot must preserve the source resolution")
        a, b = raw.convert("RGB"), cc.convert("RGB")
    if not _stripes(original.read_bytes(), cmy=True)[0]:
        raise RuntimeError("Missing video pixels in clean frame")
    diff = ImageChops.difference(a, b).getbbox()
    if not diff or diff[1] < 128 or diff[3] > 160:
        raise RuntimeError(f"Unexpected caption bounds {diff}")
    # A clean CMY frame contains no neutral white pixels. Only the second
    # export should have the bright foreground and dark backing of the cue.
    if any(min(rgb) >= 200 for rgb in a.getdata()):
        raise RuntimeError("Unexpected text or controls in original")
    changed = b.crop(diff)
    if (
        sum(min(rgb) >= 200 for rgb in changed.getdata()) < 5
        or sum(max(rgb) < 105 for rgb in changed.getdata()) < 25
    ):
        raise RuntimeError("No visible subtitle in captioned PNG")
    print("Saved original and captioned PNGs", a.size, "difference", diff, flush=True)


def _pip_stripes(png):
    """Find a PiP-sized block of saturated CMY, rejecting the system's faded icon overlay."""
    with Image.open(io.BytesIO(png)) as image:
        width = 144
        height = round(width * image.height / image.width)
        pixels = image.convert("RGB").resize((width, height)).load()
    profiles = defaultdict(list)
    for y in range(height):
        row = []
        for x in range(width):
            rgb = pixels[x, y]
            low, middle, _ = sorted(rgb)
            row.append(rgb.index(low) if low <= 75 and middle >= 175 else -1)
        colored = [x for x, stripe in enumerate(row) if stripe >= 0]
        if not colored:
            continue
        left, right = colored[0], colored[-1] + 1
        span = right - left
        if not width * 0.20 <= span <= width * 0.80:
            continue
        bars = row[left:right]
        if bars.count(-1) <= span * 0.10 and min(bars.count(c) for c in range(3)) >= span * 0.20:
            profiles[left, right].append((y, bars))
    for (left, right), rows in sorted(profiles.items(), key=lambda item: -len(item[1])):
        # Rounded corners and the cue may cover some rows. A narrow UI strip
        # or an icon still cannot account for most of a 16:9 video rectangle.
        video_height = (right - left) * 9 / 16
        center = rows[0][0] + video_height / 2
        if len(rows) >= video_height * 0.62 and any(abs(y - center) <= 2 for y, _ in rows):
            return left, [Counter(col).most_common(1)[0][0] for col in zip(*(r for _, r in rows))]
    return None


def _shiori_pinned(tasks):
    # Android 11 and newer releases write the task fields in different orders.
    return (
        re.search(
            rf"(?mi)^\s*\*?\s*Task\{{(?=[^\n}}]*{re.escape(PACKAGE)}/)"
            r"(?=[^\n}]*\b(?:mode|windowingMode)=pinned\b)",
            tasks,
        )
        is not None
    )


def _pip_changes(first, current):
    """Count changed color columns, excluding overlays and incomparable windows."""
    if first is None or current is None:
        return None
    first_left, first_columns = first
    left, columns = current
    if abs(first_left - left) > 1 or abs(len(first_columns) - len(columns)) > 2:
        return None
    start = max(first_left, left)
    end = min(first_left + len(first_columns), left + len(columns))
    return sum(
        first_columns[x - first_left] != columns[x - left]
        and min(first_columns[x - first_left], columns[x - left]) >= 0
        for x in range(start, end)
    )


def _check_pip_motion(adb, shell, output):
    deadline = time.monotonic() + 12
    first = None
    pinned = False
    while time.monotonic() < deadline:
        tasks = shell("dumpsys activity activities")
        if not _shiori_pinned(tasks):
            first = None
            time.sleep(0.5)
            continue
        if not pinned:
            pinned = True
            (output / "pip.txt").write_text(tasks + "\n")
            # Allow the OS time to finish swapping to the pinned window.
            deadline = time.monotonic() + 12
        png = adb("exec-out", "screencap", "-p")
        current = _pip_stripes(png)
        if current is None:
            first = None
        else:
            changes = _pip_changes(first, current)
            if changes is None:
                first = current
                (output / "pip-first.png").write_bytes(png)
            elif changes >= max(5, len(current[1]) // 10):
                tasks = shell("dumpsys activity activities")
                if _shiori_pinned(tasks):
                    (output / "pip.txt").write_text(tasks + "\n")
                    (output / "pip.png").write_bytes(png)
                    print(f"System PiP playing ({changes} changed columns)", flush=True)
                    return
                first = None
        time.sleep(0.5)
    if pinned:
        (output / "pip-last.png").write_bytes(png)
        raise RuntimeError("Pinned Shiori window never showed two moving, unobscured AV1 frames")
    raise RuntimeError("Failed to enter system picture-in-picture")


def _check_pip_interruption(adb, shell, output, probe):
    """An interruption must leave a visible, paused video and respect the new owner."""
    def sample(stage):
        png = adb("exec-out", "screencap", "-p")
        (output / f"pip-{stage}.png").write_bytes(png)
        bars = _pip_stripes(png)
        if bars is None or not _shiori_pinned(shell("dumpsys activity activities")):
            raise RuntimeError(f"Missing visible Shiori PiP during {stage}")
        return bars

    def expect_paused(first, stage):
        # A moving 10 fps fixture crosses multiple columns between samples.
        # Allow one column of edge rounding after the foreground app changes.
        time.sleep(1.5)
        changed = _pip_changes(first, sample(stage))
        if changed is None or changed > 2:
            raise RuntimeError(f"PiP moved or resumed during {stage} ({changed} columns)")

    probe.start()
    time.sleep(1)
    paused = sample("interrupted")
    expect_paused(paused, "held")
    probe.assert_held()
    probe.finish()
    expect_paused(paused, "released")
    print("PiP retained the paused frame during and after audio interruption", flush=True)


def _check_brightness_and_back(adb, shell, output):
    """Swipe both ways during VP9 playback, then leave the player."""
    bars, width, y = _stripes((output / "progress.png").read_bytes(), cmy=False)
    if not bars:
        raise RuntimeError("No VP9 picture for brightness test")
    setting = "settings get system screen_brightness"
    system = shell(setting)
    readings = {"system": system}

    def expect(stage, previous=None):
        # Both Android 11 and 15 omit sbrt from LayoutParams at the system
        # default. A missing activity must not count as a successful reset.
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            window = shell(f"dumpsys window {PACKAGE}")
            if f"package={PACKAGE} " in window and "mAttrs=" in window:
                match = re.search(r"mAttrs=.*?\bsbrt=([\d.]+)", window)
                level = float(match.group(1)) if match else None
                readings[stage] = level
                if previous is None and level is None:
                    return
                if previous is not None and level is not None:
                    change = level - previous if stage == "up" else previous - level
                    if change >= 0.01:
                        return level
            time.sleep(0.15)
        raise RuntimeError(f"Unexpected window brightness at {stage}: {readings}")

    expect("before")
    # Start away from the nearest limit, including a fully lit emulator.
    level = (128 if system == "null" else int(system)) / 255
    step = width // 5 if level >= 0.5 else -(width // 5)
    x = width // 6
    for dy in (step, -step):
        stage = "down" if dy > 0 else "up"
        shell(f"input swipe {x} {y} {x} {y + dy} 600")
        level = expect(stage, level)
        (output / f"brightness-{stage}.png").write_bytes(adb("exec-out", "screencap", "-p"))
        if shell(setting) != system:
            raise RuntimeError("Player changed global screen brightness")
    shell("input keyevent KEYCODE_BACK")
    expect("restored")
    if shell(setting) != system:
        raise RuntimeError("Leaving the player changed global screen brightness")
    (output / "brightness.json").write_text(json.dumps(readings, indent=2) + "\n")
    print("Verified player window brightness", readings, flush=True)


def _press_action(shell, png, density, offset):
    # Use the actual video rectangle, including the device's status-bar
    # inset. The HUD auto-hides faster than an accessibility dump on ARM.
    bars, width, y = _stripes(png, cmy=True)
    if not bars:
        raise RuntimeError("No CMY picture for player action tests")
    top = round(y - width * 9 / 32 + 22 * density)
    x = width - round(offset * density)
    shell(f"input tap {width // 2} {y}; sleep 0.65; input tap {x} {top}")


def _check_chip(output, stage, label):
    """Require both dark fill and visible bright lettering inside an unselected chip."""
    bounds = _bounds((output / f"{stage}.xml").read_text(), (label,))
    with Image.open(output / f"{stage}.png") as frame:
        if not bounds or bounds[2] > frame.width or bounds[3] > frame.height:
            raise RuntimeError(f"Missing {label} in {stage}")
        left, top, right, bottom = bounds
        # Ignore the outline and touch padding around the text.
        dx, dy = (right - left) // 8, (bottom - top) // 4
        area = frame.crop((left + dx, top + dy, right - dx, bottom - dy))
        levels = area.convert("L").histogram()
    dark, bright, total = sum(levels[:86]), sum(levels[220:]), sum(levels)
    print("Player chip", label, bounds, "dark/bright/total", dark, bright, total, flush=True)
    if dark < total // 2 or bright < max(8, total // 100):
        raise RuntimeError(f"Low contrast for {label} in {stage}.png")


def _check_player_theme(adb, shell, tap, output, density, *, compact):
    """Force opposite system and app modes only on this disposable AVD."""
    previous = shell("cmd uimode night").removeprefix("Night mode: ")
    if previous not in ("yes", "no", "auto", "custom", "custom_schedule", "custom_bedtime"):
        raise RuntimeError("Cannot determine the AVD night mode to restore")
    try:
        shell("cmd uimode night yes")
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            config = shell("am get-config")
            if re.search(r"\bnight\b", config):
                break
            time.sleep(0.2)
        else:
            raise RuntimeError(f"System did not switch to dark mode: {config}")
        (output / "system-night.txt").write_text(config + "\n")
        time.sleep(0.8)
        png = adb("exec-out", "screencap", "-p")
        (output / "player-light.png").write_bytes(png)
        with Image.open(io.BytesIO(png)) as frame:
            # The area below the video must still have the app's light theme.
            body = frame.crop((0, frame.height // 2, frame.width, frame.height * 9 // 10))
            levels = body.convert("L").histogram()
            if sum(levels[190:]) < sum(levels) // 2:
                raise RuntimeError("Player page did not stay light in dark system mode")
        _press_action(shell, png, density, 30)
        if compact:
            # Newer panels contain additional controls above the aspect ratio.
            # Inspect the unselected chip without changing the video fit.
            tap("more", "Sleep timer", snapshot=True)
            tap("more-sleep", "Sleep timer", required=("15 min",), snapshot=True)
            tap("more-aspect", "Crop", snapshot=True, scroll="panel", press=False)
            shell("input keyevent KEYCODE_BACK")
        else:
            tap("more-aspect", "Sleep timer", required=("Crop",), snapshot=True)
            tap("more-sleep", "Close", required=("15 min",), snapshot=True)
        _check_chip(output, "more-aspect", "Crop")
        _check_chip(output, "more-sleep", "15 min")
    finally:
        restored = shell(f"cmd uimode night {previous}")
        time.sleep(0.5)
    if restored != f"Night mode: {previous}":
        raise RuntimeError(f"Failed to restore night mode: {restored}")


def _check_player_actions(adb, shell, tap, output, stack, *, density, more_button, compact, probe):
    av1 = (output / "AV1/progress.png").read_bytes()

    def press_action(offset):
        # The More button is the new rightmost action. Keep the original
        # offsets when testing archived APKs without this button.
        _press_action(shell, av1, density, offset + (44 if more_button else 0))

    folder = "/sdcard/Pictures/Shiori"
    if shell(f"test ! -e {folder} && echo empty") != "empty":
        raise RuntimeError("Expected no previous screenshot directory on a clean AVD")
    if compact:
        # Inline capture moved to More. The former screen position opens PiP.
        _press_action(shell, av1, density, 30)
        tap("more-capture", "Take screenshot", required=("Sleep timer",), snapshot=True)
    else:
        press_action(30)
    tap("capture", "Save image", required=("With subtitles",), snapshot=True)
    tap("capture-saved", "Original", required=("Screenshot saved",))
    tap("capture-clean", "Save image", snapshot=True)
    tap("capture-complete", "Close", required=("Screenshot saved",))
    names = shell(f"ls -1 {folder}").splitlines()
    raw = next((n for n in names if re.fullmatch(r"Shiori-\d+\.png", n)), None)
    if not raw or raw[:-4] + "-cc.png" not in names:
        raise RuntimeError("Both exports must come from the same preview")
    for name, artifact in [
        (raw, "original.png"),
        (raw[:-4] + "-cc.png", "captioned.png"),
    ]:
        path = f"{folder}/{name}"
        stack.callback(shell, f"rm -f {path}")
        (output / artifact).write_bytes(adb("exec-out", "cat", path))
    _check_exports(output / "original.png", output / "captioned.png")

    # A previously playing video must resume after dismissing the preview.
    deadline = time.monotonic() + 18
    first = None
    while time.monotonic() < deadline:
        time.sleep(0.6)
        png = adb("exec-out", "screencap", "-p")
        columns, _, _ = _stripes(png, cmy=True)
        if not columns:
            continue
        if first and sum(a != b and min(a, b) >= 0 for a, b in zip(first, columns)) >= 10:
            (output / "resumed.png").write_bytes(png)
            break
        first = first or columns
    else:
        raise RuntimeError("Playback did not resume after capture")
    if "feature:android.software.picture_in_picture" not in shell("pm list features").splitlines():
        print("PiP unavailable on this AVD", flush=True)
        return
    if compact:
        shell("input keyevent KEYCODE_HOME")
    else:
        press_action(74)
    _check_pip_motion(adb, shell, output)
    if probe is not None:
        _check_pip_interruption(adb, shell, output, probe)


def _check_bangumi(adb, shell, tap, output, launch, *, discovery):
    """Exercise both intents and an offline resume, with no source or account."""
    tap("back-to-home", "首页", required=("偏好设置",))
    tap("switch-mode", "切换追番模式 · 英配动漫", required=("首页",), snapshot=True)
    tap("choose-mainland", "大陆追番", required=("英配动漫",), snapshot=True)
    tap("confirm-mainland", "使用此模式", required=("添加追番动漫源", "添加聚合片源"))
    tap("mainland-home", "Bangumi", required=("首页",), dark=True)
    tap("mainland-library", "首页", required=("探索",), dark=True)

    # ACTION_VIEW on a warm engine first. The offline index must supply the
    # title and the local playlist must remain usable with zero active sources.
    subject = "https://bgm.tv/subject/400602"
    shell(f"am start -W -a android.intent.action.VIEW -d {subject} -n {PACKAGE}/.MainActivity")
    start = tap("bangumi-detail", "播放 1", required=("葬送的芙莉莲",), dark=True)
    clip = next(c for c in CLIPS if c.name == "H264")
    saved = _watch(adb, shell, output / "bangumi", clip, "bgm:400602", start, 5)

    # Verify the mode and the resume point across two clean process restarts.
    shell(launch)
    # The discovery home no longer repeats the library's progress shelf.
    marker = "切换追番模式 · 大陆追番" if discovery else "继续观看"
    tap("mainland-after-restart", "Bangumi", required=(marker,), dark=True)
    shell(f"{launch} -a android.intent.action.VIEW -d shiori://bangumi/subject/400602")
    start = tap("bangumi-resume", "续看 1", required=("葬送的芙莉莲",), dark=True)
    _watch(adb, shell, output / "bangumi-resumed", clip, "bgm:400602", start, saved)
    print("Verified Bangumi mode, both links, local playback and resume", flush=True)


def check_playback(serial: str, output: Path):
    """Called only after compare_releases verifies a new AVD and installs the APKs."""
    if not re.fullmatch(r"emulator-\d+", serial):
        raise ValueError("A disposable emulator is required")

    def adb(*args):
        return subprocess.check_output(["adb", "-s", serial, *args], timeout=120)

    def shell(command):
        return adb("shell", command).decode().strip()

    if (
        shell("getprop ro.kernel.qemu") != "1"
        or shell("getprop sys.boot_completed") != "1"
        or shell("am get-current-user") != "0"
    ):
        raise RuntimeError("Expected the primary user on an Android SDK emulator")
    output.mkdir(parents=True, exist_ok=False)
    token = "shiori-test-" + secrets.token_hex(6)
    remote = f"{DATA}/app_flutter/shiori_downloads/{token}"
    dump = f"/data/local/tmp/{token}.xml"
    density = int(re.findall(r"density: (\d+)", shell("wm density"))[-1]) / 160

    def tap(stage, *labels, required=(), dark=None, snapshot=False, scroll=None, press=True):
        deadline = time.monotonic() + 45
        swipes = 0
        while time.monotonic() < deadline:
            xml = shell(
                f"rm -f {dump}; uiautomator dump {dump} >/dev/null 2>&1; "
                f"if [ -s {dump} ]; then cat {dump}; fi"
            )
            if xml.startswith("<"):
                (output / f"{stage}.xml").write_text(xml + "\n")
                # Group cards open episode management on their title. Use
                # the dedicated play control when present. Older releases
                # expose only the original flat, tappable episode labels.
                if stage.startswith("offline-") and (
                    "Play offline · " in xml or "离线播放 · " in xml
                ):
                    bounds = _bounds(
                        xml, [f"{prefix} · {labels[0]}" for prefix in ("Play offline", "离线播放")]
                    )
                else:
                    bounds = _bounds(xml, labels)
                ready = bounds and (not required or _bounds(xml, required))
                if scroll == "panel":
                    # A modal player sheet has no dock. A partially revealed
                    # row at the bottom cannot be used for the contrast check.
                    if bounds and bounds[3] - bounds[1] < 24 * density:
                        ready = False
                    if not ready and swipes < 3:
                        with Image.open(io.BytesIO(adb("exec-out", "screencap", "-p"))) as frame:
                            x, height = frame.width // 2, frame.height
                        shell(f"input swipe {x} {height * 3 // 4} {x} {height * 2 // 5} 500")
                        swipes += 1
                        continue
                elif scroll and (dock := _bounds(xml, ("Settings", "设置"))):
                    # The floating dock can cover the appearance controls
                    # even while Flutter exposes them to accessibility.
                    safe_bottom = (dock[1] + dock[3]) // 2 - 44 * density
                    if scroll == "down" and bounds and (bounds[1] + bounds[3]) // 2 >= safe_bottom:
                        ready = False
                    if not ready and swipes < 4:
                        x, height = dock[0] // 2, dock[1]
                        start, end = height * 3 // 4, height // 3
                        if scroll == "up":
                            start, end = end, start
                        shell(f"input swipe {x} {start} {x} {end} 500")
                        swipes += 1
                        continue
                if ready:
                    if dark is not None:
                        # Wait out any in-flight palette transition. The status and
                        # navigation bars alone cannot change the majority of pixels.
                        png = adb("exec-out", "screencap", "-p")
                        with Image.open(io.BytesIO(png)) as frame:
                            pixels = ImageOps.grayscale(frame).histogram()
                        if (sum(pixels[:128]) > sum(pixels[128:])) != dark:
                            continue
                        (output / f"{stage}.png").write_bytes(png)
                    if snapshot:
                        (output / f"{stage}.png").write_bytes(adb("exec-out", "screencap", "-p"))
                    if stage == "theater":
                        _check_subtitle(xml, output / "H264/progress.png")
                    if not press:
                        return
                    left, top, right, bottom = bounds
                    start = time.monotonic()
                    shell(f"input tap {(left + right) // 2} {(top + bottom) // 2}")
                    return start
            time.sleep(0.5)
        raise RuntimeError(f"Missing {labels}, {required} or expected theme on {stage}")

    def restore_adb():
        adb("unroot")
        adb("wait-for-device")

    def cleanup():
        # Only files in our new directory and preferences bearing our random token.
        shell(f"am force-stop {PACKAGE}")
        shell(f"""
            for p in {PREFS} {PREFS}.bak; do
                if grep -qF {token} "$p" 2>/dev/null; then rm "$p"; fi
            done
            rm -f {dump} {remote}/task.xml
            for d in {remote}/*; do
                if [ -d "$d" ] && [ ! -L "$d" ]; then
                    rm -f "$d"/en.vtt "$d"/index.m3u8 "$d"/index*.ts "$d"/index*.m4s "$d"/init.mp4 "$d"/video.webm
                    rmdir "$d"
                fi
            done
            rmdir {remote}
        """)

    with tempfile.TemporaryDirectory() as temp, ExitStack() as stack:
        folder = Path(temp)
        version = re.search(r"versionCode=(\d+)", shell(f"dumpsys package {PACKAGE}"))
        if not version:
            raise RuntimeError("Unknown installed version code")
        code = int(version.group(1))
        new_controls = code >= 100000
        compact = code >= 190000
        _fixture(folder, token, remote, bangumi=code >= 90000, force_light=new_controls)
        if shell("id -u") != "0":
            adb("root")
            stack.callback(restore_adb)
            adb("wait-for-device")
        if shell("id -u") != "0":
            raise RuntimeError("Use a rootable AOSP or Google APIs emulator")
        shell(f"am force-stop {PACKAGE}")
        # Never replace preferences, follow links or reuse an existing download.
        shell(f"""
            set -e
            cd {DATA}
            uid=$(stat -c %u .)
            test "$uid" -ge 10000
            for d in shared_prefs app_flutter app_flutter/shiori_downloads; do
                test ! -L "$d"
                if [ ! -d "$d" ]; then
                    mkdir "$d"
                    chown "$uid:$uid" "$d"
                    restorecon -D "{DATA}/$d"
                fi
            done
            for p in {PREFS} {PREFS}.bak; do test ! -e "$p"; test ! -L "$p"; done
            test -z "$(ls -A app_flutter/shiori_downloads)"
            mkdir {remote}
        """)
        stack.callback(cleanup)
        try:
            probe = None
            if compact and "feature:android.software.picture_in_picture" in shell(
                "pm list features"
            ).splitlines():
                probe = stack.enter_context(temporary_probe(adb, shell, output))
            adb("push", *map(str, sorted(folder.iterdir())), remote + "/")
            shell(f"""
                set -e
                uid=$(stat -c %u {DATA})
                chown -R "$uid:$uid" {remote}
                restorecon -DRF {remote}
                ln {remote}/task.xml {PREFS}
            """)
            shell(f"am start -W -n {PACKAGE}/.MainActivity")
            tap("home", "Library", "书签匣")
            tap("library", "Offline", "离线缓存")
            position = 0
            for clip in CLIPS:
                if clip.audio == "dub":
                    # The app seeks to the previous position when switching tracks.
                    start = tap("theater", "Dub", "DUB", "DUB 配音")
                else:
                    if new_controls and clip.name == "AV1":
                        _check_brightness_and_back(adb, shell, output / "VP9")
                    elif not clip.hls:
                        shell("input keyevent KEYCODE_BACK")
                    start = tap(f"offline-{clip.name}", clip.name, scroll="down")
                    position = 0
                position = _watch(
                    adb,
                    shell,
                    output / clip.name,
                    clip,
                    clip.slug(token),
                    start,
                    position,
                )
                if new_controls and clip.name == "HEVC":
                    _check_player_theme(adb, shell, tap, output, density, compact=compact)

            # The workflow also accepts archived APKs without these actions.
            if code >= 60000:
                _check_player_actions(
                    adb, shell, tap, output, stack, density=density, more_button=new_controls,
                    compact=compact, probe=probe,
                )

            # Use the same release UI, including persistence across process death.
            # Keep these preference changes out of all cold-start measurements.
            launch = f"am start -S -W -n {PACKAGE}/.MainActivity"
            shell(launch)
            tap("en-home", "Settings", dark=False)
            tap("en-settings", "简体中文", required=("Language",), dark=False, scroll="down")
            tap("zh-settings", "深色", required=("界面语言",), dark=False, scroll="down")
            tap("dark-settings", "放送表", required=("偏好设置",), dark=True, scroll="up")
            tap("dark-schedule", "AniList", required=("每日放送表",), dark=True)
            tap("dark-anilist", "书签匣", required=("发现", "同步"), dark=True)
            tap("dark-library", "首页", required=("离线缓存",), dark=True)
            shell(launch)
            tap("dark-home", "设置", required=("首页",), dark=True)
            print("Verified Chinese and dark mode after a cold restart", flush=True)
            if code >= 90000:
                _check_bangumi(adb, shell, tap, output, launch, discovery=compact)
        except Exception:
            with suppress(subprocess.SubprocessError):
                (output / "failure.png").write_bytes(adb("exec-out", "screencap", "-p"))
            # Inspect the stalled process only after the playback deadline.
            # A visible first frame does not imply the audio clock is running.
            for name, command in {
                "logcat": "logcat -d -t 4000",
                "window": f"dumpsys window {PACKAGE}",
                "audio": "dumpsys media.audio_flinger",
                "policy": "dumpsys media.audio_policy",
                "codecs": "dumpsys media.codec",
                "threads": f"pid=$(pidof -s {PACKAGE}) && debuggerd -b $pid 2>&1",
                "audio-later": "dumpsys media.audio_flinger",
            }.items():
                with suppress(subprocess.SubprocessError):
                    (output / f"{name}.txt").write_bytes(adb("shell", command))
            raise
