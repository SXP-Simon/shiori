"""Isolated Shiori end-to-end offline playback on a fresh Windows-hosted Actions VM."""

import ctypes as c
import itertools
import json
import os
import runpy
import secrets
import struct
import subprocess
import sys
import tempfile
import time
import zlib
from ctypes import wintypes as w
from pathlib import Path


def isolated_paths():
    env = os.environ
    if not (
        sys.platform == "win32"
        and c.sizeof(c.c_void_p) == 8
        and env.get("GITHUB_ACTIONS") == "true"
        and env.get("RUNNER_OS") == "Windows"
        and env.get("RUNNER_ENVIRONMENT", env.get("SHIORI_RUNNER")) == "github-hosted"
        and env.get("USERNAME", "").lower() == "runneradmin"
    ):
        raise RuntimeError("Requires a fresh GitHub-hosted Windows x64 runner")
    exe = (Path(sys.argv[1]) / "shiori.exe").resolve(strict=True)
    roots = [Path(env[k]).resolve(strict=True) for k in ("RUNNER_TEMP", "GITHUB_WORKSPACE")]
    if not any(root in exe.parents for root in roots):
        raise RuntimeError("Bundle must be extracted inside the runner workspace or temp directory")
    appdata = Path(env["APPDATA"]).resolve(strict=True)
    if appdata != Path(env["USERPROFILE"]).resolve(strict=True) / "AppData/Roaming":
        raise RuntimeError("Refusing redirected roaming data")
    prefs = appdata / "io.shiori.nouveau/Shiori/shared_preferences.json"
    if prefs.resolve() != prefs or os.path.lexists(prefs.parent):
        raise RuntimeError("Run before the first Shiori launch on an unused runner")
    subprocess.run(
        [
            "powershell.exe",
            "-NoProfile",
            "-NonInteractive",
            "-Command",
            "if (Get-Process -Name shiori -ErrorAction SilentlyContinue) { exit 1 }",
        ],
        check=True,
        timeout=15,
    )
    return exe, prefs, roots[0]


def record(path, slug):
    generate = runpy.run_path(str(Path(__file__).with_name("windows_mpv_smoke.py")))["fixture"]
    # Extend the same synthetic clip to span at least two five-second checkpoints.
    generate.__globals__.update(W=192, H=108, COUNT=160)
    generate(path)
    link = f"https://example.invalid/{slug}"
    return {
        "id": f"{slug}|1|sub",
        "animeSlug": slug,
        "episodeNumber": 1,
        "enTitle": slug,
        "jpTitle": slug,
        "audio": "sub",
        "watchUrl": link + "/1",
        "infoUrl": link,
        "status": "completed",
        "progress": 1,
        "updatedAtMs": 1,
        "totalSegments": 1,
        "downloadedSegments": 1,
        "bytesDownloaded": path.stat().st_size,
        "localPlaylistPath": str(path),
        "localDirPath": str(path.parent),
    }


def observe(process, prefs, task):
    user, gdi = c.WinDLL("user32", use_last_error=True), c.WinDLL("gdi32", use_last_error=True)
    ptr, integer = c.c_void_p, c.c_int

    def bind(lib, name, ret, *args):
        fn = getattr(lib, name)
        fn.argtypes, fn.restype = args, ret
        return fn

    bind(user, "SetProcessDpiAwarenessContext", integer, ptr)(-4)
    find = bind(user, "FindWindowExW", ptr, ptr, ptr, c.c_wchar_p, c.c_wchar_p)
    owner = bind(user, "GetWindowThreadProcessId", w.DWORD, ptr, c.POINTER(w.DWORD))
    visible = bind(user, "IsWindowVisible", integer, ptr)
    rect = bind(user, "GetClientRect", integer, ptr, c.POINTER(w.RECT))
    dpi = bind(user, "GetDpiForWindow", w.UINT, ptr)
    move = bind(user, "MoveWindow", integer, ptr, integer, integer, integer, integer, integer)
    post = bind(user, "PostMessageW", integer, ptr, w.UINT, w.WPARAM, w.LPARAM)

    def owned(hwnd):
        pid = w.DWORD()
        if process.poll() is not None:
            raise RuntimeError(f"Shiori exited with {process.returncode}")
        return hwnd and owner(hwnd, c.byref(pid)) and pid.value == process.pid

    def require(hwnd):
        if not owned(hwnd) or not visible(hwnd):
            raise RuntimeError("Lost the launched Shiori window")

    window_class = bind(user, "GetClassNameW", integer, ptr, ptr, integer)
    reported = set()

    def inspect(parent=None):
        hwnd = None
        while hwnd := find(parent, hwnd, None, None):
            if not owned(hwnd):
                continue
            name = c.create_unicode_buffer(256)
            if not window_class(hwnd, name, 256):
                continue
            if (name.value, visible(hwnd)) not in reported:
                reported.add((name.value, visible(hwnd)))
                print("App window class", name.value, bool(parent), bool(visible(hwnd)), flush=True)
            if visible(hwnd):
                yield hwnd, name.value

    top = view = None
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline and not view:
        for candidate, name in inspect():
            if not name.startswith("FLUTTER_RUNNER_WIN32_WINDOW"):
                continue
            for child, childname in inspect(candidate):
                if childname.startswith(("FLUTTERVIEW", "FLUTTER_HOST_WINDOW")):
                    top, view = candidate, child
                    break
            if view:
                break
        if not view:
            time.sleep(0.2)
    require(top)
    require(view)
    factor = dpi(top) / 96
    if not 0.9 <= factor <= 2:
        raise RuntimeError(f"Unsupported DPI scale {factor}")
    if not move(top, 12, 12, round(676 * factor), round(600 * factor), 1):
        raise c.WinError()
    time.sleep(4)
    bounds = w.RECT()
    if not rect(view, c.byref(bounds)):
        raise c.WinError()
    width, height = bounds.right, bounds.bottom
    if not (600 <= width / factor <= 700 and 480 <= height / factor <= 620):
        raise RuntimeError(f"Unexpected client dimensions {width}x{height}, scale {factor}")

    def tap(label, x, y):
        # Directed messages only. Never move the cursor or use global SendInput.
        x, y = round(x), round(y)
        print(label, x, y, flush=True)
        for msg, state in ((0x200, 0), (0x201, 1), (0x202, 0)):
            require(view)
            if not post(view, msg, state, x | y << 16):
                raise c.WinError()
            time.sleep(0.06)
        time.sleep(1)

    # Optional pixel evidence confined to this process's client. A compositor
    # can return blank pixels for a D3D swapchain, so report it separately.
    dc = bind(gdi, "CreateCompatibleDC", ptr, ptr)(None)
    dib = bind(gdi, "CreateDIBSection", ptr, ptr, ptr, w.UINT, c.POINTER(ptr), ptr, w.DWORD)
    select = bind(gdi, "SelectObject", ptr, ptr, ptr)
    capture = bind(user, "PrintWindow", integer, ptr, ptr, w.UINT)
    pixels = ptr()
    bmi = c.create_string_buffer(struct.pack("<IiiHH6I", 40, width, -height, 1, 32, *([0] * 6)))
    bitmap = dib(dc, bmi, 0, c.byref(pixels), None, 0)
    old = select(dc, bitmap) if bitmap else None

    def snap(tag):
        require(view)
        if not (old and pixels and (capture(view, dc, 3) or capture(top, dc, 3))):
            return

        def chunk(t, block):
            return (
                struct.pack(">I", len(block)) + t + block + struct.pack(">I", zlib.crc32(t + block))
            )

        source = c.string_at(pixels.value, width * height * 4)
        image = bytearray()
        for y in range(height):
            row = source[y * width * 4 : (y + 1) * width * 4]
            rgb = bytearray(width * 3)
            rgb[0::3], rgb[1::3], rgb[2::3] = row[2::4], row[1::4], row[0::4]
            image.append(0)
            image.extend(rgb)
        header = struct.pack(">2I5B", width, height, 8, 2, 0, 0, 0)
        png = (
            b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(image))
            + chunk(b"IEND", b"")
        )
        Path("app-" + tag + ".png").write_bytes(png)
        print("App screenshot", tag, len(png), flush=True)

    # NouveauAdaptiveShell compact dock, last PrismSegmentedPill, first PrismListRow.
    print("client", width, height, "scale", factor, "pid", process.pid, flush=True)
    snap("home")
    tap("Library", width / 2 + 72 * factor, height - 47 * factor)
    snap("library")
    tap("Offline", width - 66 * factor, 42 * factor)
    snap("offline")
    tap("Open local episode", width / 2, 157 * factor)

    snap("theater")

    def marker():
        if not (old and pixels and capture(view, dc, 3)):
            return None
        for y in range(70, min(300, height), 12):
            row = c.string_at(pixels.value + y * width * 4, width * 4)
            green = [
                x for x in range(width) if row[4 * x + 1] > 100 + max(row[4 * x], row[4 * x + 2])
            ]
            if len(green) < width / 3:
                continue
            for x, right in itertools.pairwise(green):
                if 4 <= right - x <= 30 and min(row[4 * (x + 2) : 4 * (x + 2) + 3]) > 120:
                    return x
        return None

    slug, seen, columns = task["animeSlug"], [], []
    try:
        deadline = time.monotonic() + 28
        while time.monotonic() < deadline:
            require(view)
            if len(columns) < 2:
                x = marker()
                if x is not None and (not columns or x - columns[0] >= 10):
                    columns.append(x)
            try:
                outer = json.loads(prefs.read_text(encoding="utf-8"))
                progress = json.loads(outer.get("flutter.shiori_progress_v1", "{}")).get(slug, {})
            except (OSError, ValueError):  # shared_preferences rewrites the entire file
                time.sleep(0.1)
                continue
            pos, updated = progress.get("positionSeconds", 0), progress.get("updatedAtMs", 0)
            if (
                progress.get("episodeWatchUrl") == task["watchUrl"]
                and progress.get("episodeNumber") == 1
                and progress.get("audio") == "sub"
                and abs(progress.get("durationSeconds", 0) - 16) <= 1
                and pos >= 1
                and updated > 0
                and (not seen or updated > seen[-1][1])
            ):
                snap("progress-" + str(pos))
                seen.append([pos, updated])
                print("checkpoint", seen[-1], flush=True)
                if pos >= seen[0][0] + 3:
                    return {
                        "positions_and_timestamps": seen,
                        "duration": progress["durationSeconds"],
                        "moving_marker": len(columns) == 2,
                        "observed_columns": columns,
                    }
            time.sleep(0.35)
        raise RuntimeError(f"Playback did not advance: checkpoints={seen}, marker={columns}")
    finally:
        if old:
            select(dc, old)
        if bitmap:
            bind(gdi, "DeleteObject", integer, ptr)(bitmap)
        if dc:
            bind(gdi, "DeleteDC", integer, ptr)(dc)
        if owned(top):
            post(top, 0x10, 0, 0)


def main():
    exe, prefs, temp = isolated_paths()
    slug = "shiori-ci-" + secrets.token_hex(6)
    with tempfile.TemporaryDirectory(dir=temp, prefix=slug) as folder:
        task = record(Path(folder) / "episode.avi", slug)
        values = {
            "flutter.shiori_downloads_v1": json.dumps([task]),
            "flutter.shiori_app_language_v1": "en",
            "flutter.shiori.updates.autoCheck": False,
        }
        prefs.parent.mkdir(parents=True, exist_ok=False)
        with prefs.open("x", encoding="utf-8") as file:
            json.dump(values, file)
        # Per-child HTTP proxy only, without changing the runner's network settings.
        env = dict(os.environ, HTTP_PROXY="127.0.0.1:1", HTTPS_PROXY="127.0.0.1:1", NO_PROXY="")
        try:
            process = subprocess.Popen([str(exe)], cwd=exe.parent, env=env)
            try:
                result = observe(process, prefs, task)
            finally:
                try:
                    process.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    process.terminate()
                    process.wait(timeout=8)
        finally:
            if (
                prefs.resolve() == prefs
                and prefs.is_file()
                and slug in prefs.read_text(encoding="utf-8")
            ):
                prefs.unlink()
                if not any(prefs.parent.iterdir()):
                    prefs.parent.rmdir()
        print(json.dumps(result))


if __name__ == "__main__":
    main()
