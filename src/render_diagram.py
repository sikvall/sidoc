#!/usr/bin/env python3
"""Render diagram code blocks (Graphviz/dot, Mermaid, PlantUML) to PNG or PDF.

Uses a SHA-256 content-addressed cache in .cache/diagrams/ so identical diagrams
are never re-rendered unnecessarily and are automatically deduplicated in EPUB.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

GRAPHVIZ_ENGINES = {
    "dot": "dot",
    "graphviz": "dot",
    "neato": "neato",
    "fdp": "fdp",
    "circo": "circo",
    "twopi": "twopi",
}


def render_diagram(
    lang: str,
    code: str,
    fmt: str,
    cache_dir: Path,
    dpi: int,
) -> dict:
    cache_dir.mkdir(parents=True, exist_ok=True)
    key_material = json.dumps(
        {
            "v": 1,
            "lang": lang,
            "format": fmt,
            "dpi": dpi if fmt == "png" else 0,
            "code": code,
        },
        sort_keys=True,
    ).encode("utf-8")
    digest = hashlib.sha256(key_material).hexdigest()

    out_path = cache_dir / f"{digest}.{fmt}"
    if out_path.exists() and out_path.stat().st_size > 0:
        return {"path": str(out_path.resolve())}

    with tempfile.TemporaryDirectory(prefix="sidoc-diagram-") as tmpdir:
        tmp = Path(tmpdir)
        tmp_out = tmp / f"diagram.{fmt}"

        if lang in GRAPHVIZ_ENGINES:
            dot_bin = shutil.which("dot")
            if not dot_bin:
                raise RuntimeError(
                    "Graphviz ('dot') is not installed. Install graphviz to render dot/graphviz diagrams."
                )
            engine = GRAPHVIZ_ENGINES[lang]
            cmd = [dot_bin, f"-K{engine}", f"-T{fmt}"]
            if fmt == "png":
                cmd.append(f"-Gdpi={dpi}")
            cmd.extend(["-o", str(tmp_out)])
            proc = subprocess.run(
                cmd,
                input=code,
                capture_output=True,
                text=True,
                check=False,
            )
            if proc.returncode != 0 or not tmp_out.exists():
                raise RuntimeError(
                    f"Graphviz ({engine}) failed:\n{proc.stderr or proc.stdout}"
                )

        elif lang == "mermaid":
            mmdc_bin = shutil.which("mmdc")
            if not mmdc_bin:
                raise RuntimeError(
                    "Mermaid CLI ('mmdc') is not installed. "
                    "Install '@mermaid-js/mermaid-cli' (or use Graphviz ```dot``` diagrams which work out of the box)."
                )
            in_file = tmp / "diagram.mmd"
            in_file.write_text(code, encoding="utf-8")
            cmd = [mmdc_bin, "-i", str(in_file), "-o", str(tmp_out), "-b", "transparent"]
            if fmt == "pdf":
                cmd.append("--pdfFit")
            else:
                cmd.extend(["-s", "2"])
            proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if proc.returncode != 0 or not tmp_out.exists():
                raise RuntimeError(
                    f"Mermaid (mmdc) failed:\n{proc.stderr or proc.stdout}"
                )

        elif lang == "plantuml":
            puml_bin = shutil.which("plantuml")
            if not puml_bin:
                raise RuntimeError(
                    "PlantUML ('plantuml') is not installed. Install plantuml to render PlantUML diagrams."
                )
            in_file = tmp / "diagram.puml"
            in_file.write_text(code, encoding="utf-8")
            flag = "-tpdf" if fmt == "pdf" else "-tpng"
            cmd = [puml_bin, flag, "-o", str(tmp), str(in_file)]
            proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if proc.returncode != 0 or not tmp_out.exists():
                raise RuntimeError(
                    f"PlantUML failed:\n{proc.stderr or proc.stdout}"
                )
        else:
            raise RuntimeError(f"Unsupported diagram language: {lang}")

        # Atomic move into cache
        staged = cache_dir / f".{digest}.{os.getpid()}.{fmt}"
        shutil.copy2(tmp_out, staged)
        os.replace(staged, out_path)
        return {"path": str(out_path.resolve())}


def main() -> int:
    parser = argparse.ArgumentParser(description="Render diagram blocks to PNG or PDF.")
    parser.add_argument("--lang", required=True)
    parser.add_argument("--format", choices=("png", "pdf"), default="png")
    parser.add_argument(
        "--cache-dir",
        default=os.environ.get("SIDOC_DIAGRAM_CACHE", ".cache/diagrams"),
    )
    parser.add_argument(
        "--dpi",
        type=int,
        default=int(os.environ.get("DIAGRAM_DPI", "300")),
    )
    args = parser.parse_args()

    code = sys.stdin.read()
    if not code.strip():
        sys.stderr.write("render_diagram.py: empty diagram block\n")
        return 1

    try:
        meta = render_diagram(
            lang=args.lang.lower(),
            code=code,
            fmt=args.format,
            cache_dir=Path(args.cache_dir),
            dpi=args.dpi,
        )
        sys.stdout.write(json.dumps(meta))
        return 0
    except Exception as exc:
        sys.stderr.write(f"render_diagram.py error: {exc}\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
