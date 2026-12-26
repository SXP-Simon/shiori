"""Link media-kit v1.1.7 default with Android packed relocations and EGL/HLS fixes."""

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

    @property
    def compiler(self):
        if self.cpu == "arm":
            return "armv7a-linux-androideabi21-clang"
        return f"{self.cpu}-linux-android21-clang"


TARGETS = {
    "armeabi-v7a": Target(
        "arm",
        "Oct  4 2025 13:03:24",
        "8aa2b23d16d941a8d685b8eb995b1cb31677ed3e28c55c776954eb1618ab1a2e",
        "fa9e8dae2cefe58d085f199616ad11724699784a45c3e764764db8ba9de5cee8",
    ),
    "arm64-v8a": Target(
        "aarch64",
        "Oct  4 2025 13:05:44",
        "adf83fde58a9f6751ce6e83b9b187f651425d53ec0e20da04deb8dfb4aa775e1",
        "7d8ee6d1d34b81bb07ffa5c6b5e56e415e236432391341c68297567d680bda4f",
    ),
    "x86_64": Target(
        "x86_64",
        "Oct  4 2025 13:11:32",
        "f030e9a1a4d4664e89d7160a3d4528cd5875ee023ff6262e16e95aac28ffaec5",
        "6ddfb89e68a7c2ee5743a449f8ee588344a17de4cda644e58ae48a1ea207c671",
    ),
}
HLS_PATCH = Path(__file__).resolve().with_name("ffmpeg-hls.patch")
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
    untar(f"FFmpeg-{FFMPEG}.tar.gz", Path("ffmpeg"))
    for patch in sorted(Path("kit/buildscripts/patches/ffmpeg").glob("*.patch")):
        apply(patch, "ffmpeg")
    untar(
        f"libass-{LIBASS}.tar.gz",
        include / "ass",
        "*/libass/ass.h",
        "*/libass/ass_types.h",
        strip=2,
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


def apply(patch: Path, directory="mpv"):
    with patch.open("rb") as stream:
        run("patch", "--batch", "--fuzz=0", "-p1", cwd=directory, stdin=stream)


def prepare_demuxers(prefix: Path, target: Target, jobs: int):
    # Compile just these two translation units. Their original machine code
    # and relocations must match the upstream .a before applying our patch.
    # The original codec, protocol and format registries stay in the link.
    build = Path("ffmpeg/_build")
    build.mkdir()
    cpu = {"arm": "armv7-a", "aarch64": "armv8-a", "x86_64": "generic"}[target.cpu]
    triple = f"{target.cpu}-linux-android"
    # Keep the random build path out of the matching debug archive.
    extra = ["-fdebug-compilation-dir=."]
    if target.cpu == "arm":
        triple += "eabi"
        extra.extend(["-mfpu=neon", "-mcpu=cortex-a8"])
    flags = (
        "--target-os=android --enable-cross-compile --ar=llvm-ar --nm=llvm-nm "
        "--ranlib=llvm-ranlib --pkg-config=pkg-config --disable-x86asm "
        "--disable-autodetect --disable-gpl --disable-nonfree --enable-version3 "
        "--enable-static --disable-shared --disable-stripping --disable-everything "
        "--disable-doc --disable-avdevice --disable-postproc --disable-programs "
        "--disable-gray --disable-swscale-alpha --enable-small --enable-optimizations "
        "--enable-runtime-cpudetect --enable-decoder=h263,mpeg4 --enable-zlib "
        "--enable-jni --enable-mediacodec --enable-demuxer=mov,hls --enable-protocol=http "
        "--enable-hwaccels --enable-bsfs --enable-network"
    )
    run(
        "../configure",
        f"--cross-prefix={triple}-",
        f"--cc={target.compiler}",
        "--extra-cflags=" + " ".join(extra),
        f"--arch={target.cpu}",
        f"--cpu={cpu}",
        *flags.split(),
        cwd=build,
    )
    include = prefix / "include"
    for directory in (
        "libavcodec",
        "libavfilter",
        "libavformat",
        "libavutil",
        "libswresample",
        "libswscale",
    ):
        dest = include / directory
        dest.mkdir()
        for header in Path("ffmpeg", directory).glob("*.h"):
            shutil.copyfile(header, dest / header.name)
    shutil.copyfile(build / "libavutil/avconfig.h", include / "libavutil/avconfig.h")
    archive = prefix / "lib/libavformat.a"
    objects = [Path("libavformat/hls.o"), Path("libavformat/mov.o")]

    def rebuild(*, verify=False):
        run("make", "-j", str(jobs), *objects, cwd=build)
        if verify:
            for obj in objects:
                with Path("upstream.o").open("wb") as out:
                    run("llvm-ar", "p", archive, obj.name, stdout=out)
                run("llvm-strip", "--strip-debug", "upstream.o", "-o", "original.o")
                run("llvm-strip", "--strip-debug", build / obj, "-o", "rebuilt.o")
                if Path("original.o").read_bytes() != Path("rebuilt.o").read_bytes():
                    raise ValueError(f"Upstream object mismatch: {obj}")
        run("llvm-ar", "r", archive, *objects, cwd=build)

    rebuild(verify=True)
    return rebuild


def replace_mpv_text(file, old, new):
    path = Path("mpv") / file
    text = path.read_text()
    if text.count(old) != 1:
        raise ValueError(f"Unexpected metadata in {path}")
    path.write_text(text.replace(old, new))


def restore_version(target: Target):
    # Restore the archived version metadata. The release tarball lacks Git tags
    # and the r25c compiler does not honor SOURCE_DATE_EPOCH for __DATE__.
    replace_mpv_text("common/version.h.in", '__DATE__ " " __TIME__', f'"{target.timestamp}"')
    replace_mpv_text(
        "common/meson.build",
        "['git', 'describe', '--always', '--tags', '--dirty']",
        "['printf', 'v0.36.0-549-g78d43740f5-dirty']",
    )


def configure(prefix: Path, target: Target, *, optimized: bool):
    compile_args = []
    level = 2 if optimized else 1
    link_args = [f"-Wl,-O{level},--icf=safe", "-Wl,-z,max-page-size=16384", "-Wl,--threads=1"]
    if optimized:
        # Let LLD emit APS2 and GNU hash directly. Only hide FFmpeg's private
        # namespace. Keep the media-kit codec registry and all public APIs.
        local = prefix / "private.map"
        local.write_text("{ local: ff_*; };\n")
        compile_args = ["-ffunction-sections", "-fdata-sections"]
        link_args.extend(
            [
                "-Wl,--hash-style=gnu,--pack-dyn-relocs=android,--gc-sections",
                f"-Wl,--version-script={local}",
            ]
        )
    cross = prefix / "crossfile.txt"
    cross.write_text(f"""[built-in options]
buildtype = 'release'
wrap_mode = 'nodownload'
c_args = {compile_args!r}
c_link_args = {link_args!r}
[binaries]
c = '{target.compiler}'
cpp = '{target.compiler}++'
ar = 'llvm-ar'
nm = 'llvm-nm'
strip = 'llvm-strip'
pkg-config = 'pkg-config'
[host_machine]
system = 'android'
cpu_family = '{target.cpu}'
cpu = '{"armv7a" if target.cpu == "arm" else target.cpu}'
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
    replace_mpv_text(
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
    if not (tools / target.compiler).is_file():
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
        restore_version(target)
        rebuild_demuxers = prepare_demuxers(prefix, target, args.jobs)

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
            configure(prefix, target, optimized=False)
            artifacts.append(Path("upstream.so"))
            build("rebuilt", target.stock)
            Path("mpv/_build").rename("mpv/_control")
        apply(HLS_PATCH, "ffmpeg")
        rebuild_demuxers()
        apply(cache / "egl.diff")
        configure(prefix, target, optimized=True)
        build("fallback", target.patched)
        output.mkdir(parents=True)
        for artifact in artifacts:
            shutil.copyfile(artifact, output / artifact.name)


if __name__ == "__main__":
    main()
