"""Offline test of the libmpv DLL in an extracted Shiori Windows x64 bundle."""

import ctypes as c
import hashlib
import json
import struct
import sys
import tempfile
import threading
import time
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

W, H, FPS, COUNT = 96, 64, 10, 80
P, S, I = c.c_void_p, c.c_char_p, c.c_int


def fixture(path):
    """A small indexed AVI with lossless PNG frames and silent mono PCM."""

    def chunk(tag, data):
        return tag + struct.pack("<I", len(data)) + data + bytes(len(data) % 2)

    def png(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    def stream(kind, codec, scale, rate, length, size, fmt, w=0, h=0):
        header = struct.pack(
            "<4s4sIHH8I4h",
            kind,
            codec,
            0,
            0,
            0,
            0,
            scale,
            rate,
            0,
            length,
            0,
            0xFFFFFFFF,
            size,
            0,
            0,
            w,
            h,
        )
        return chunk(b"LIST", b"strl" + chunk(b"strh", header) + chunk(b"strf", fmt))

    avih = struct.pack("<14I", 1000000 // FPS, 0, 0, 0x10, COUNT, 0, 2, 0, W, H, 0, 0, 0, 0)
    bitmap = struct.pack("<IiiHH4sI4I", 40, W, H, 1, 24, b"MPNG", W * H * 3, 0, 0, 0, 0)
    pcm = struct.pack("<HHIIHH", 1, 1, 8000, 16000, 2, 16)
    video = stream(b"vids", b"MPNG", 1, FPS, COUNT, 0, bitmap, W, H)
    audio = stream(b"auds", bytes(4), 2, 16000, COUNT * 8000 // FPS, 2, pcm)
    header = chunk(b"LIST", b"hdrl" + chunk(b"avih", avih) + video + audio)
    signature = b"\x89PNG\r\n\x1a\n" + png(b"IHDR", struct.pack(">2I5B", W, H, 8, 2, 0, 0, 0))
    movie, index = bytearray(b"movi"), bytearray()
    for i in range(COUNT):
        color = b"\xf0\x10\x10" if i < 20 else b"\x10\xf0\x10"
        # The first white column encodes the zero-based frame number.
        row = b"\0" + color * (8 + i) + b"\xff" * 9 + color * (W - 11 - i)
        frame = signature + png(b"IDAT", zlib.compress(row * H)) + png(b"IEND", b"")
        for tag, data in ((b"00dc", frame), (b"01wb", bytes(16000 // FPS))):
            index += struct.pack("<4sIII", tag, 0x10, len(movie), len(data))
            movie += chunk(tag, data)
    path.write_bytes(
        chunk(b"RIFF", b"AVI " + header + chunk(b"LIST", movie) + chunk(b"idx1", index))
    )


class Param(c.Structure):
    _fields_ = [("type", I), ("data", P)]


def smoke(dll, movie):
    lib = c.CDLL(str(dll))

    def bind(name, result, *args):
        fn = getattr(lib, "mpv_" + name)
        fn.restype, fn.argtypes = result, args
        return fn

    error = bind("error_string", S, I)
    option = bind("set_option_string", I, P, S, S)
    command = bind("command", I, P, c.POINTER(S))
    get = bind("get_property_string", P, P, S)
    release = bind("free", None, P)
    create = bind("render_context_create", I, c.POINTER(P), P, c.POINTER(Param))
    update = bind("render_context_update", c.c_uint64, P)
    render = bind("render_context_render", I, P, c.POINTER(Param))
    ctx = P()
    handle = bind("create", P)()
    if not handle:
        raise RuntimeError("mpv_create returned NULL")

    def check(rc):
        if rc < 0:
            raise RuntimeError(error(rc).decode())

    def cmd(*args):
        check(command(handle, (S * (len(args) + 1))(*(x.encode() for x in args), None)))

    def prop(name):
        ptr = get(handle, name.encode())
        if ptr:
            try:
                return c.string_at(ptr).decode()
            finally:
                release(ptr)

    frames, stop = [], threading.Event()

    def draw():
        # mpv/render.h: SW_SIZE, SW_FORMAT, SW_STRIDE, SW_POINTER. Keep this
        # thread independent of the synchronous player API to avoid deadlocks.
        size, stride = (I * 2)(W, H), c.c_size_t(W * 4)
        raw = c.create_string_buffer(stride.value * H + 63)
        addr = (c.addressof(raw) + 63) & ~63
        fmt, block = c.create_string_buffer(b"rgb0"), I(0)
        params = (Param * 6)(
            (17, c.addressof(size)),
            (18, c.addressof(fmt)),
            (19, c.addressof(stride)),
            (20, addr),
            (12, c.addressof(block)),
            (0, None),
        )
        while not stop.wait(0.005):
            if update(ctx) & 1:
                check(render(ctx, params))
                row = c.string_at(addr + stride.value * (H // 2), stride.value)
                x = next((x for x in range(W) if min(row[4 * x : 4 * x + 3]) > 200), None)
                if x is not None:
                    frames.append((x - 8, list(row[:3])))

    def position():
        return float(prop("time-pos") or "-1")

    def wait(label, ok):
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            if worker.done():
                worker.result()
            if ok():
                return
            time.sleep(0.02)
        raise RuntimeError(f"{label}: t={position()}, frames={frames[-5:]}, pause={prop('pause')}")

    try:
        for key, value in {
            "config": "no",
            "load-scripts": "no",
            "ao": "null",
            "vo": "libmpv",
            "hwdec": "no",
            "osd-level": "0",
            "idle": "yes",
        }.items():
            check(option(handle, key.encode(), value.encode()))
        check(bind("initialize", I, P)(handle))
        api = c.create_string_buffer(b"sw")
        check(create(c.byref(ctx), handle, (Param * 2)((1, c.addressof(api)), (0, None))))
        with ThreadPoolExecutor(max_workers=1) as pool:
            worker = pool.submit(draw)
            try:
                cmd("loadfile", str(movie))
                wait("play", lambda: position() >= 0.4 and len({n for n, _ in frames}) >= 3)
                cmd("set", "pause", "yes")
                wait("pause", lambda: prop("pause") == "yes")
                paused = position()
                time.sleep(0.35)
                if abs(position() - paused) > 0.11 or frames[0][1][0] < 180:
                    raise RuntimeError("Playback did not pause or red frame missing")
                info = {
                    k: prop(k)
                    for k in (
                        "mpv-version",
                        "width",
                        "height",
                        "current-ao",
                        "audio-codec-name",
                        "audio-params/samplerate",
                        "video-format",
                    )
                }
                if (
                    info["width"],
                    info["height"],
                    info["current-ao"],
                    info["audio-params/samplerate"],
                ) != (str(W), str(H), "null", "8000"):
                    raise RuntimeError(info)
                before = len(frames)
                cmd("seek", "4.0", "absolute+exact")
                wait(
                    "seek",
                    lambda: (
                        abs(position() - 4) < 0.11
                        and len(frames) > before
                        and frames[-1][0] == 40
                        and frames[-1][1][1] > 180
                    ),
                )
                target, pixel = position(), frames[-1]
                cmd("set", "pause", "no")
                wait("resume", lambda: position() >= 4.4 and frames[-1][0] >= 44)
                info.update(
                    paused=paused,
                    seek=target,
                    seek_frame_rgb=pixel,
                    resumed=position(),
                    last_frame=frames[-1][0],
                    unique_frames=len({n for n, _ in frames}),
                )
                cmd("stop")
            finally:
                stop.set()
                worker.result()
    finally:
        if ctx:
            bind("render_context_free", None, P)(ctx)
        bind("terminate_destroy", None, P)(handle)
    return info


if __name__ == "__main__":
    dll = (Path(sys.argv[1]) / "libmpv-2.dll").resolve(strict=True)
    with tempfile.TemporaryDirectory() as tmp:
        movie = Path(tmp) / "offline.avi"
        fixture(movie)
        result = smoke(dll, movie)
        print(json.dumps(dict(dll_sha256=hashlib.sha256(dll.read_bytes()).hexdigest(), **result)))
