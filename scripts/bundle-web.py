#!/usr/bin/env python3
"""把 ES modules 打成单个经典脚本，供 iOS 外壳以 file:// 加载。

WebKit 在 file:// 下按 CORS 规则拒绝 type="module"，所以打包时必须去掉模块语义。
用法： python3 scripts/bundle-web.py [--out dist-ios/www]
"""
import argparse
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# 依赖顺序：被 import 的模块必须排在前面
MODULES = [
    "src/net/errors.js",
    "src/log.js",
    "src/model.js",
    "src/net/token.js",
    "src/net/mgsign.js",
    "src/net/client.js",
    "src/net/auth.js",
    "src/app.js",
]

# 静态资源，原样复制
ASSETS = ["styles.css", "manifest.webmanifest", "assets/mark.svg", "sw.js"]

IMPORT_LINE = re.compile(r"^\s*import\s+.*?;\s*$", re.MULTILINE)
EXPORT_LINE = re.compile(r"^(\s*)export\s+(?=(?:async\s+)?(?:function|const|let|var|class|default)\b)", re.MULTILINE)


def strip_module_syntax(source: str, path: str) -> str:
    if re.search(r"^\s*import\s", source, re.MULTILINE) and any(
        "from" in line and ";" not in line for line in source.splitlines() if line.strip().startswith("import")
    ):
        raise SystemExit(f"[bundle] {path} 存在跨行 import，本脚本只处理单行写法")
    source = IMPORT_LINE.sub("", source)
    source = EXPORT_LINE.sub(r"\1", source)
    if re.search(r"^\s*(import|export)\s", source, re.MULTILINE):
        raise SystemExit(f"[bundle] {path} 仍残留模块语法，已中止")
    return source


def build(out_dir: Path) -> Path:
    parts = [
        "/* Driveframe Studio — iOS 经典脚本包，由 scripts/bundle-web.py 生成 */",
        "(function () {",
        "'use strict';",
    ]
    for rel in MODULES:
        path = ROOT / rel
        if not path.exists():
            raise SystemExit(f"[bundle] 缺少模块 {rel}")
        body = strip_module_syntax(path.read_text(encoding="utf-8"), rel)
        parts.append(f"\n/* ---- {rel} ---- */\n")
        parts.append(body.rstrip() + "\n")
    parts.append("})();\n")
    bundle = "\n".join(parts)

    if out_dir.exists():
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True)

    (out_dir / "bundle.js").write_text(bundle, encoding="utf-8")

    html = (ROOT / "index.html").read_text(encoding="utf-8")
    module_tag = re.compile(r'<script\s+type="module"\s+src="\./src/app\.js"\s*>\s*</script>')
    if not module_tag.search(html):
        raise SystemExit("[bundle] index.html 里找不到 module 脚本标签")
    # module 天然延迟执行；换成经典脚本必须显式加 defer，否则会在 DOM 就绪前运行
    html = module_tag.sub('<script src="./bundle.js" defer></script>', html)
    (out_dir / "index.html").write_text(html, encoding="utf-8")

    for rel in ASSETS:
        source = ROOT / rel
        if source.exists():
            target = out_dir / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)

    return out_dir


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default="dist-ios/www")
    args = parser.parse_args()
    out_dir = (ROOT / args.out).resolve()
    result = build(out_dir)
    bundle_size = (result / "bundle.js").stat().st_size
    print(f"[bundle] 输出 {result}")
    print(f"[bundle] bundle.js {bundle_size} 字节")
    for path in sorted(result.rglob("*")):
        if path.is_file():
            print(f"  {path.relative_to(result)}  {path.stat().st_size}")


if __name__ == "__main__":
    main()