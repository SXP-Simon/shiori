"""Backport mpv 6b8bd807 for media-kit v1.1.7 default on ARM64 and x86_64."""

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import NamedTuple


class Target(NamedTuple):
    cpu: str
    timestamp: str
    stock: str
    patched: str


TARGETS = {
    "arm64-v8a": Target(
        "aarch64",
        "Oct  4 2025 13:05:44",
        "adf83fde58a9f6751ce6e83b9b187f651425d53ec0e20da04deb8dfb4aa775e1",
        "74340ba30c7bca3bb3b4fb5b6dedff25a4d68cb16f122d066041d8c1e3deb9e2",
    ),
    "x86_64": Target(
        "x86_64",
        "Oct  4 2025 13:11:32",
        "f030e9a1a4d4664e89d7160a3d4528cd5875ee023ff6262e16e95aac28ffaec5",
        "16404ebe8c02a9982326fc6e083302efa1f8727456f1564e4b1914f2e0b7484f",
    ),
}
NDK = "25.2.9519653"
REVISION = "78d43740f52db817d98bcf24fb30a76ab6fa13ff"
MEDIA_KIT = "fe8c3ac1a91c09aa6fb1deccbc833f1bafa54768"
FFMPEG = "ea3d24bbe3c58b171e55fe2151fc7ffaca3ab3d2"
LIBASS = "e8ad72accd3a84268275a9385beb701c9284e5b3"
EGL_FIX = "6b8bd8072fc2abcc14183f91e31f5823481e5614"
MESON = "meson-1.2.3-py3-none-any.whl"
BUILDER = "https://github.com/media-kit/libmpv-android-video-build"
PYPI = "https://files.pythonhosted.org/packages/b0/74/73a0d5264f04c9193d2d588400ae913a167911b4342320cbdde3040b753d"

SOURCES = {
    f"mpv-{REVISION}.tar.gz": (
        f"https://codeload.github.com/mpv-player/mpv/tar.gz/{REVISION}",
        "678889728708141e97d283b2a7ef9953aa3102127a4c2aacefaf1adcb211915d",
    ),
    f"libmpv-android-video-build-{MEDIA_KIT}.tar.gz": (
        f"https://codeload.github.com/media-kit/libmpv-android-video-build/tar.gz/{MEDIA_KIT}",
        "c278bc8789ebaad45a23afd9588bb77e051714892f7f0367356e1cc6ebfe4c62",
    ),
    f"libass-{LIBASS}.tar.gz": (
        f"https://codeload.github.com/libass/libass/tar.gz/{LIBASS}",
        "ce22a60e5abd265106e854ac5f4346d449c7943c519560bd128d763de1fb3a76",
    ),
    f"FFmpeg-{FFMPEG}.tar.gz": (
        f"https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/{FFMPEG}",
        "aacce24d5bb6c67fbf1e3343bc15a6977ad700cdb4f43c8551f6544fa54ab7ec",
    ),
    "debug-symbols-default.zip": (
        f"{BUILDER}/releases/download/v1.1.7/debug-symbols-default.zip",
        "4b2e5a007112897015880a498cafb442aef67b482f588c6da73bc80c6dca24df",
    ),
    "egl.diff": (
        f"https://github.com/mpv-player/mpv/commit/{EGL_FIX}.patch",
        "f2b25eacdcdce7889b27baa309e1cc05d4f26ffbda585a10ab5e380bf1f55e17",
    ),
    MESON: (
        f"{PYPI}/{MESON}",
        "17d9124ffad38f5bbb6b198a8de5ecc55ebcd164d35a1d9dae06b8de0605a252",
    ),
}


def check_hash(source: Path, expected: str) -> None:
    digest = hashlib.sha256()
    with source.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != expected:
        raise ValueError(f"Unexpected digest for {source}: {digest.hexdigest()}")


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def fetch(cache: Path, sources=SOURCES) -> None:
    cache.mkdir(exist_ok=True, parents=True)
    for name, (url, digest) in sources.items():
        source = cache / name
        if not source.exists():
            with tempfile.NamedTemporaryFile(dir=cache, delete=False) as tmp:
                download = Path(tmp.name)
            try:
                run("curl", "--proto", "=https", "-fsSL", "--retry", "3", url, "-o", download)
                check_hash(download, digest)
                download.replace(source)
            finally:
                download.unlink(missing_ok=True)
        check_hash(source, digest)


def prepare(cache: Path, prefix: Path, target: Target):
    def untar(name, dest, *files, strip=1):
        dest.mkdir(exist_ok=True, parents=True)
        run(
            "tar",
            "-xzf",
            cache / name,
            "-C",
            dest,
            f"--strip-components={strip}",
            "--wildcards",
            "--no-wildcards-match-slash",
            *files,
        )

    include = prefix / "include"
    untar(f"mpv-{REVISION}.tar.gz", Path("mpv"))
    untar(f"libmpv-android-video-build-{MEDIA_KIT}.tar.gz", Path("kit"))
    untar(f"FFmpeg-{FFMPEG}.tar.gz", include, "*/libav*/*.h", "*/libsw*/*.h")
    untar(
        f"libass-{LIBASS}.tar.gz",
        include / "ass",
        "*/libass/ass.h",
        "*/libass/ass_types.h",
        strip=2,
    )
    # FFmpeg sets these public ABI flags identically on both targets.
    (include / "libavutil/avconfig.h").write_text(
        "#pragma once\n#define AV_HAVE_BIGENDIAN 0\n#define AV_HAVE_FAST_UNALIGNED 1\n"
    )
    run("unzip", "-q", cache / "debug-symbols-default.zip", f"prefix/{prefix.name}/lib/*")
    run("unzip", "-q", cache / MESON, "-d", "tools")
    # Upstream .pc files use /usr/local.
    (prefix / "usr").mkdir()
    (prefix / "usr/local").mkdir()
    for name in ("include", "lib"):
        (prefix / "usr/local" / name).symlink_to(prefix / name, target_is_directory=True)
    run("llvm-strip", "--strip-all", prefix / "lib/libmpv.so", "-o", "upstream.so")
    check_hash(Path("upstream.so"), target.stock)
    apply(Path("kit/buildscripts/patches/mpv/mpv_lavc_set_java_vm.patch"))


def apply(patch: Path):
    with patch.open("rb") as stream:
        run("patch", "--batch", "--fuzz=0", "-p1", cwd="mpv", stdin=stream)


def configure(prefix: Path, target: Target):
    # Restore the archived version metadata. The release tarball lacks Git tags
    # and the r25c compiler does not honor SOURCE_DATE_EPOCH for __DATE__.
    def replace(file, old, new):
        path = Path("mpv") / file
        text = path.read_text()
        if text.count(old) != 1:
            raise ValueError(f"Unexpected metadata in {path}")
        path.write_text(text.replace(old, new))

    replace("common/version.h.in", '__DATE__ " " __TIME__', f'"{target.timestamp}"')
    replace(
        "common/meson.build",
        "['git', 'describe', '--always', '--tags', '--dirty']",
        "['printf', 'v0.36.0-549-g78d43740f5-dirty']",
    )
    cross = prefix / "crossfile.txt"
    cross.write_text(f"""[built-in options]
buildtype = 'release'
wrap_mode = 'nodownload'
c_link_args = ['-Wl,-O1,--icf=safe', '-Wl,-z,max-page-size=16384', '-Wl,--threads=1']
[binaries]
c = '{target.cpu}-linux-android21-clang'
cpp = '{target.cpu}-linux-android21-clang++'
ar = 'llvm-ar'
nm = 'llvm-nm'
strip = 'llvm-strip'
pkg-config = 'pkg-config'
[host_machine]
system = 'android'
cpu_family = '{target.cpu}'
cpu = '{target.cpu}'
endian = 'little'
""")
    flags = (
        "--prefer-static --default-library shared -Dgpl=false -Dlibmpv=true "
        "-Dlua=disabled -Dcplayer=false -Diconv=disabled -Dvulkan=disabled "
        "-Dlibplacebo=disabled -Dmanpage-build=disabled"
    )
    run(
        sys.executable,
        "-m",
        "mesonbuild.mesonmain",
        "setup",
        "_build",
        "--cross-file",
        cross,
        *flags.split(),
        cwd="mpv",
    )
    # Normalize the path in the informational configuration string only.
    replace(
        "_build/config.h",
        str(cross),
        "/home/runner/work/libmpv-android-video-build/libmpv-android-video-build/"
        f"buildscripts/prefix/{prefix.name}/crossfile.txt",
    )
    # Normalize pkgconf's libm order to the original Ubuntu linker invocation.
    ninja = Path("mpv/_build/build.ninja")
    lines = ninja.read_text().splitlines(keepends=True)
    for i, line in enumerate(lines):
        if line.startswith(" LINK_ARGS = ") and "libharfbuzz.a " in line:
            args = line.split()
            args.remove("-lm")
            args.insert(next(j for j, s in enumerate(args) if s.endswith("/libharfbuzz.a")), "-lm")
            lines[i] = " " + " ".join(args) + "\n"
    ninja.write_text("".join(lines))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New output directory")
    parser.add_argument("--abi", choices=TARGETS, default="x86_64")
    parser.add_argument(
        "--unstripped", action="store_true", help="Keep matching unstripped libraries"
    )
    parser.add_argument("--cache", type=Path, help="Optional persistent archive cache")
    parser.add_argument("--ndk", type=Path, help=f"Linux x86_64 NDK {NDK}")
    parser.add_argument("--jobs", type=int, default=1)
    parser.add_argument("--verify-control", action="store_true", help="Also rebuild stock libmpv")
    args = parser.parse_args()
    output = args.output.resolve()
    target = TARGETS[args.abi]
    if args.jobs < 1 or output.exists():
        parser.error("Use a new output directory and at least one job")
    ndk = (args.ndk or Path(os.environ["ANDROID_HOME"]) / "ndk" / NDK).resolve()
    tools = ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin"
    if f"Pkg.Revision = {NDK}" not in (ndk / "source.properties").read_text().splitlines():
        parser.error(f"Expected NDK {NDK} in {ndk}")
    if not (tools / f"{target.cpu}-linux-android21-clang").is_file():
        parser.error(f"Missing Linux x86_64 NDK binaries in {tools}")
    with tempfile.TemporaryDirectory(prefix="shiori-mpv-") as work:
        root = Path(work).resolve()
        cache = args.cache.resolve() if args.cache else root / "inputs"
        fetch(cache)
        prefix = root / "prefix" / args.abi
        for key in [
            "PKG_CONFIG_PATH",
            "CFLAGS",
            "CXXFLAGS",
            "CPPFLAGS",
            "LDFLAGS",
            "CC",
            "CXX",
            "CPATH",
            "LIBRARY_PATH",
            "C_INCLUDE_PATH",
            "CPLUS_INCLUDE_PATH",
        ]:
            os.environ.pop(key, None)
        os.environ.update(
            PATH=f"{tools}:{os.environ['PATH']}",
            PYTHONPATH=str(root / "tools"),
            PYTHONDONTWRITEBYTECODE="1",
            PKG_CONFIG_SYSROOT_DIR=str(prefix),
            PKG_CONFIG_LIBDIR=str(prefix / "lib/pkgconfig"),
            TZ="UTC",
            LC_ALL="C.UTF-8",
            TMPDIR=str(root),
        )
        os.chdir(root)
        prepare(cache, prefix, target)
        configure(prefix, target)

        artifacts = []

        def build(stem, expected):
            library = Path("mpv/_build/libmpv.so")
            stripped = Path(f"{stem}.so")
            run("ninja", "-C", library.parent, "-j", str(args.jobs), library.name)
            run("llvm-strip", "--strip-all", library, "-o", stripped)
            check_hash(stripped, expected)
            print(f"{expected}  {stripped}")
            artifacts.append(stripped)
            if args.unstripped:
                unstripped = Path(f"{stem}-unstripped.so")
                shutil.copyfile(library, unstripped)
                artifacts.append(unstripped)

        if args.verify_control:
            artifacts.append(Path("upstream.so"))
            build("rebuilt", target.stock)
        apply(cache / "egl.diff")
        build("fallback", target.patched)
        output.mkdir(parents=True)
        for artifact in artifacts:
            shutil.copyfile(artifact, output / artifact.name)


if __name__ == "__main__":
    main()
