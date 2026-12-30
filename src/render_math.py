#!/usr/bin/env python3
"""Render TeX or MathML math expressions to transparent high-DPI PNG images.

Uses latex + dvipng with a SHA-256 content-addressed cache and baseline depth
measurement so inline formulas align naturally in EPUB readers.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))
from mathml2tex import mathml_to_tex  # noqa: E402

DEPTH_RE = re.compile(r"depth=(-?\d+)")


def build_tex_document(tex_expr: str, display: str, font_size: str, tex_font: str) -> str:
    font_pkg = f"\\usepackage{{{tex_font}}}\n" if tex_font else ""
    if display == "block":
        body = f"\\[\\displaystyle {tex_expr}\\]"
    else:
        body = f"${tex_expr}$"

    return (
        f"\\documentclass[{font_size}]{{article}}\n"
        "\\usepackage[utf8]{inputenc}\n"
        "\\usepackage[T1]{fontenc}\n"
        "\\usepackage{amsmath}\n"
        "\\usepackage{amssymb}\n"
        "\\usepackage{amsfonts}\n"
        f"{font_pkg}"
        "\\usepackage[active,tightpage]{preview}\n"
        "\\setlength\\PreviewBorder{1pt}\n"
        "\\pagestyle{empty}\n"
        "\\begin{document}\n"
        "\\begin{preview}\n"
        f"{body}\n"
        "\\end{preview}\n"
        "\\end{document}\n"
    )


def render_to_png(
    tex_expr: str,
    display: str,
    cache_dir: Path,
    dpi: int,
    font_size: str,
    tex_font: str,
) -> dict:
    cache_dir.mkdir(parents=True, exist_ok=True)
    key_material = json.dumps(
        {
            "v": 1,
            "display": display,
            "dpi": dpi,
            "font_size": font_size,
            "tex_font": tex_font,
            "tex": tex_expr,
        },
        sort_keys=True,
    ).encode("utf-8")
    digest = hashlib.sha256(key_material).hexdigest()

    png_path = cache_dir / f"{digest}.png"
    meta_path = cache_dir / f"{digest}.json"

    if png_path.exists() and meta_path.exists():
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
            meta["path"] = str(png_path.resolve())
            return meta
        except Exception:
            pass

    tex_source = build_tex_document(tex_expr, display, font_size, tex_font)

    with tempfile.TemporaryDirectory(prefix="sidoc-math-") as tmpdir:
        tmp = Path(tmpdir)
        tex_file = tmp / "formula.tex"
        dvi_file = tmp / "formula.dvi"
        out_png = tmp / "formula.png"
        tex_file.write_text(tex_source, encoding="utf-8")

        latex_proc = subprocess.run(
            [
                "latex",
                "-interaction=nonstopmode",
                "-halt-on-error",
                "-output-directory",
                str(tmp),
                str(tex_file),
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        if latex_proc.returncode != 0 or not dvi_file.exists():
            raise RuntimeError(
                f"latex failed for expression '{tex_expr}':\n{latex_proc.stdout}\n{latex_proc.stderr}"
            )

        dvipng_proc = subprocess.run(
            [
                "dvipng",
                "-D",
                str(dpi),
                "-T",
                "tight",
                "-bg",
                "Transparent",
                "--depth",
                "-o",
                str(out_png),
                str(dvi_file),
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        if dvipng_proc.returncode != 0 or not out_png.exists():
            raise RuntimeError(
                f"dvipng failed for expression '{tex_expr}':\n{dvipng_proc.stdout}\n{dvipng_proc.stderr}"
            )

        depth_px = 0
        m = DEPTH_RE.search(dvipng_proc.stdout + "\n" + dvipng_proc.stderr)
        if m:
            depth_px = int(m.group(1))

        with Image.open(out_png) as img:
            width_px, height_px = img.size

        # Atomic move into cache
        tmp_png = cache_dir / f".{digest}.{os.getpid()}.png"
        tmp_meta = cache_dir / f".{digest}.{os.getpid()}.json"
        shutil.copy2(out_png, tmp_png)

        meta = {
            "path": str(png_path.resolve()),
            "depth_px": depth_px,
            "width_px": width_px,
            "height_px": height_px,
            "dpi": dpi,
            "tex": tex_expr,
        }
        tmp_meta.write_text(json.dumps(meta), encoding="utf-8")
        os.replace(tmp_png, png_path)
        os.replace(tmp_meta, meta_path)
        return meta


def main() -> int:
    parser = argparse.ArgumentParser(description="Render TeX or MathML math to PNG.")
    parser.add_argument("--type", choices=("tex", "mathml"), required=True)
    parser.add_argument("--display", choices=("inline", "block"), default="inline")
    parser.add_argument(
        "--cache-dir",
        default=os.environ.get("SIDOC_MATH_CACHE", ".cache/math"),
    )
    parser.add_argument(
        "--dpi",
        type=int,
        default=int(os.environ.get("MATH_DPI", "300")),
    )
    parser.add_argument(
        "--font-size",
        default=os.environ.get("MATH_FONT_SIZE", "10pt"),
    )
    parser.add_argument(
        "--tex-font",
        default=os.environ.get("MATH_TEX_FONT", "mathpazo"),
    )
    args = parser.parse_args()

    raw = sys.stdin.read().strip()
    if not raw:
        sys.stderr.write("render_math.py: empty math input\n")
        return 1

    try:
        tex_expr = mathml_to_tex(raw) if args.type == "mathml" else raw
        meta = render_to_png(
            tex_expr=tex_expr,
            display=args.display,
            cache_dir=Path(args.cache_dir),
            dpi=args.dpi,
            font_size=args.font_size,
            tex_font=args.tex_font,
        )
        sys.stdout.write(json.dumps(meta))
        return 0
    except Exception as exc:
        sys.stderr.write(f"render_math.py error: {exc}\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
