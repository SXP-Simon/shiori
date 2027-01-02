"""Render the bilingual release body for one tag, including installer links."""

import argparse
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def highlights(path: Path, tag: str) -> list[str]:
    """Read only the requested version so previews never inherit stable notes."""
    items = []
    active = False
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("## "):
            if active:
                break
            active = line.strip() == f"## {tag}"
        elif active and line.startswith("- "):
            items.append(line[2:].strip())
    return items


def render(tag: str, repository: str) -> str:
    base = f"https://github.com/{repository}"
    download = f"{base}/releases/download/{tag}"
    zh = highlights(ROOT / "CHANGELOG.zh-CN.md", tag)
    en = highlights(ROOT / "CHANGELOG.md", tag)

    # Older clients show the first six bullets. Keep translations together
    # when both lists are complete, and never drop an untranslated change.
    if len(zh) == len(en):
        changes = [f"{a}　{b}" for a, b in zip(zh, en)]
    else:
        changes = zh + en
    if not changes:
        changes = [f"[查看版本记录 · View commits for {tag}]({base}/commits/{tag})"]

    install = Path(__file__).with_name("install.md").read_text(encoding="utf-8")
    return (
        "## 更新内容 · What’s new\n\n"
        + "".join(f"- {line}\n" for line in changes)
        + "\n"
        + install.format(
            tag=tag,
            source=f"{base}/blob/{tag}",
            download=download,
            package=f"{download}/Shiori-{tag}-",
        )
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag", help="Release tag including the v prefix")
    args = parser.parse_args()
    repository = os.environ.get("GITHUB_REPOSITORY", "umbrae-lab/shiori")
    print(render(args.tag, repository), end="")
