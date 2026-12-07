"""Build the WorkBuddy upload package from the published wardrobe skill."""
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
NAME = "naiwa-wardrobe"
SOURCE = ROOT / "skills" / NAME
DEST = ROOT / "dist" / "naiwa-wardrobe-workbuddy.zip"
HEADER = """---
name: naiwa-wardrobe
display_name: 奶蛙换装
display_name_en: Naiwa Wardrobe
description: 上传一张短袖照片，给奶蛙换装，自动存入当前用户的衣橱并显示桌宠。也支持给 Mac 配对远程对话衣橱。内置蓝色短袖、哪吒装和小黑裙，支持打开奶蛙、给奶蛙穿上这件、连接对话衣橱。
description_zh: 把一张短袖照片穿到奶蛙身上，在 Mac 或 Windows 自动保存穿搭文件和透明形象图。
description_en: Dress the included Naiwa frog from one shirt photo and open an independent floating pet on a local Windows or macOS desktop.
version: "2.4.0"
author: "JingyiLu119"
examples_zh:
  - "给奶蛙穿上这件，放到我的桌面上。"
examples_en:
  - "Put this shirt on Naiwa and show it on my desktop."
---
"""


def main():
    markdown = (SOURCE / "SKILL.md").read_text(encoding="utf-8")
    head, divider, body = markdown.partition("\n---\n")
    if not divider or not head.startswith("---\n"):
        raise ValueError("Invalid skill frontmatter")
    files = {"SKILL.md": (HEADER + body.replace("assets/naiwa-side", "templates/naiwa-side")).encode("utf-8")}
    for item in sorted((SOURCE / "scripts").rglob("*")):
        if item.is_file() and item.suffix in {".py", ".sh", ".js", ".ps1"}:
            files[item.relative_to(SOURCE).as_posix()] = item.read_bytes()
    for name in ("references/remote-wardrobe.md", "scripts/laugh-template.zip", "scripts/viewer/naiwa-mac-app.zip"):
        files[name] = (SOURCE / name).read_bytes()
    for slug in ("blue-shirt", "nezha", "black-dress"):
        rel = f"scripts/starter-outfits/{slug}.naiwa"
        files[rel] = (SOURCE / rel).read_bytes()
    for file in ("naiwa-side.png", "naiwa-side.json"):
        files["templates/" + file] = (SOURCE / "assets" / file).read_bytes()

    DEST.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(DEST, "w") as output:
        for rel, content in sorted(files.items()):
            info = ZipInfo(f"{NAME}/{rel}", (2026, 1, 1, 0, 0, 0))
            info.compress_type = ZIP_DEFLATED
            info.create_system = 3
            info.external_attr = ((0o100755 if rel.endswith(".sh") else 0o100644) << 16)
            output.writestr(info, content)
    print(DEST)


if __name__ == "__main__":
    main()
