"""Optional final step of compare_releases.py on its fresh, offline SDK emulator."""

import http.server
import io
import json
import re
import secrets
import subprocess
import tempfile
import threading
import time
import xml.etree.ElementTree as ET
from contextlib import ExitStack, suppress
from pathlib import Path
from typing import NamedTuple

from PIL import Image, ImageOps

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
    Clip("H264", "libx264 -sc_threshold 0", 32),
    Clip(
        "HEVC",
        "libx265 -preset ultrafast -x265-params "
        "pools=none:frame-threads=1:log-level=error:scenecut=0:open-gop=0",
        36,
        cmy=True,
        audio="dub",
    ),
    Clip("VP9", "libvpx-vp9 -deadline realtime -cpu-used 6", 16),
    Clip("AV1", "libaom-av1 -usage realtime -cpu-used 8", 20, cmy=True),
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
    if clip.name == "H264":
        filename = "video.mp4"
        audio = ""
        options = "-an -movflags +faststart"
    command = (
        f"ffmpeg -nostdin -v error -f lavfi -i {pattern} {audio} -t {clip.seconds} "
        f"-c:v {clip.encoder} -threads 1 -g 40 -pix_fmt yuv420p {options} {filename}"
    )
    subprocess.run(command.split(), cwd=folder, check=True, timeout=60)
    if clip.name == "H264":
        media = json.loads(
            subprocess.check_output(
                [
                    "ffprobe",
                    "-v",
                    "error",
                    "-show_entries",
                    "stream=codec_name,codec_type,duration",
                    "-of",
                    "json",
                    filename,
                ],
                cwd=folder,
                timeout=15,
            )
        )
        (video,) = media["streams"]
        if video["codec_name"] != "h264" or float(video["duration"]) != 32.0:
            raise ValueError(media)
        print("One video track and no audio", video, flush=True)
    (folder / "en.vtt").write_text(
        f"WEBVTT\n\n00:00:00.500 --> 00:00:15.000\n{SUBTITLE}\n", encoding="utf-8"
    )
    count = (folder / filename).read_text().count("#EXTINF:") if filename.endswith(".m3u8") else 1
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


def _fixture(folder, token, remote):
    tasks = [_record(folder / c.name, c.slug(token), f"{remote}/{c.name}", c) for c in CLIPS]
    prefs = ET.Element("map")
    ET.SubElement(prefs, "string", name="flutter.shiori_downloads_v1").text = json.dumps(tasks)
    ET.ElementTree(prefs).write(folder / "task.xml", encoding="utf-8", xml_declaration=True)


def serve_episode(folder, stack, adb, output):
    # Present the local master to Shiori. Keep the playlist and every fragment
    # off the emulator so that motion after switching and dragging requires HTTP.
    payload = {}
    hits = []
    for p in (folder / "HEVC").iterdir():
        if p.suffix in (".m3u8", ".m4s", ".mp4"):
            payload["/media/" + p.name] = p.read_bytes()
            p.unlink()

    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def handle(self):
            # The player can close a speculative request when seeking.
            with suppress(BrokenPipeError, ConnectionResetError):
                super().handle()

        def log_message(self, *args):
            pass

        def do_GET(self):
            if self.path == "/redirect.m3u8":
                self.send_response(302)
                self.send_header("Location", "/media/index.m3u8")
                self.send_header("Content-Length", "0")
                self.end_headers()
                hits.append(self.path)
                return
            if self.path not in payload:
                self.send_error(404)
                return
            source = payload[self.path]
            selection = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            first, last = 0, len(source) - 1
            if selection:
                first = int(selection[1])
                last = min(last, int(selection[2] or last))
                if first > last:
                    self.send_error(416)
                    return
                self.send_response(206)
                self.send_header("Content-Range", f"bytes {first}-{last}/{len(source)}")
            else:
                self.send_response(200)
            self.send_header(
                "Content-Type",
                "application/vnd.apple.mpegurl" if self.path.endswith(".m3u8") else "video/mp4",
            )
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(last + 1 - first))
            self.end_headers()
            if self.path.endswith(".m4s"):
                time.sleep(0.035)
            self.wfile.write(source[first : last + 1])
            hits.append(self.path)

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    stack.callback(server.server_close)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    stack.callback(server.shutdown)
    port = int(adb("reverse", "tcp:0", f"tcp:{server.server_port}").strip())
    stack.callback(adb, "reverse", "--remove", f"tcp:{port}")

    def report():
        (output / "http.json").write_text(json.dumps(hits, indent=2) + "\n")

    stack.callback(report)
    (folder / "HEVC" / "index.m3u8").write_text(
        f"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=300000\nhttp://127.0.0.1:{port}/redirect.m3u8\n"
    )
    return hits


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
            if clip.name == "H264":
                if "initial_position" not in stats:
                    stats["initial_position"] = stats["position_seconds"]
                    stats["initial_ms"] = elapsed
                    continue
                if stats["position_seconds"] < stats["initial_position"] + 2:
                    continue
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
                    shell(f"input swipe {width // 8} {y} {width * 7 // 8} {y} 600")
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

    def tap(stage, *labels, required=(), dark=None):
        deadline = time.monotonic() + 45
        while time.monotonic() < deadline:
            xml = shell(
                f"rm -f {dump}; uiautomator dump {dump} >/dev/null 2>&1; "
                f"if [ -s {dump} ]; then cat {dump}; fi"
            )
            if xml.startswith("<"):
                (output / f"{stage}.xml").write_text(xml + "\n")
                bounds = _bounds(xml, labels)
                if bounds and (not required or _bounds(xml, required)):
                    if dark is not None:
                        # Wait out any in-flight palette transition. The status and
                        # navigation bars alone cannot change the majority of pixels.
                        png = adb("exec-out", "screencap", "-p")
                        with Image.open(io.BytesIO(png)) as frame:
                            pixels = ImageOps.grayscale(frame).histogram()
                        if (sum(pixels[:128]) > sum(pixels[128:])) != dark:
                            continue
                        (output / f"{stage}.png").write_bytes(png)
                    if stage == "theater":
                        _check_subtitle(xml, output / "H264/progress.png")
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
                    rm -f "$d"/en.vtt "$d"/index.m3u8 "$d"/index*.ts "$d"/index*.m4s "$d"/init.mp4 "$d"/video.webm "$d"/video.mp4
                    rmdir "$d"
                fi
            done
            rmdir {remote}
        """)

    with tempfile.TemporaryDirectory() as temp, ExitStack() as stack:
        folder = Path(temp)
        _fixture(folder, token, remote)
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
            hits = serve_episode(folder, stack, adb, output)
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
                    if not clip.hls:
                        shell("input keyevent KEYCODE_BACK")
                    start = tap(f"offline-{clip.name}", clip.name)
                    position = 0
                position = _watch(
                    adb, shell, output / clip.name, clip, clip.slug(token), start, position
                )

            parts = {p for p in hits if p.endswith(".m4s")}
            print("HTTP requests", hits, flush=True)
            if (
                not {"/redirect.m3u8", "/media/index.m3u8", "/media/init.mp4"}.issubset(hits)
                or len(parts) < 3
            ):
                raise RuntimeError("Incomplete redirected HTTP playback")
            # Use the same release UI, including persistence across process death.
            # Keep these preference changes out of all cold-start measurements.
            launch = f"am start -S -W -n {PACKAGE}/.MainActivity"
            shell(launch)
            tap("en-home", "Settings", dark=False)
            tap("en-settings", "简体中文", required=("Language",), dark=False)
            tap("zh-settings", "深色", required=("界面语言",), dark=False)
            tap("dark-settings", "放送表", required=("偏好设置",), dark=True)
            tap("dark-schedule", "AniList", required=("每日放送表",), dark=True)
            tap("dark-anilist", "书签匣", required=("发现", "同步"), dark=True)
            tap("dark-library", "首页", required=("离线缓存",), dark=True)
            shell(launch)
            tap("dark-home", "设置", required=("首页",), dark=True)
            print("Verified Chinese and dark mode after a cold restart", flush=True)
        except Exception:
            with suppress(subprocess.SubprocessError):
                (output / "failure.png").write_bytes(adb("exec-out", "screencap", "-p"))
            # Inspect the stalled process only after the playback deadline.
            # A visible first frame does not imply the audio clock is running.
            for name, command in {
                "logcat": "logcat -d -t 4000",
                "audio": "dumpsys media.audio_flinger",
                "policy": "dumpsys media.audio_policy",
                "codecs": "dumpsys media.codec",
                "threads": f"pid=$(pidof -s {PACKAGE}) && debuggerd -b $pid 2>&1",
                "audio-later": "dumpsys media.audio_flinger",
            }.items():
                with suppress(subprocess.SubprocessError):
                    (output / f"{name}.txt").write_bytes(adb("shell", command))
            raise
