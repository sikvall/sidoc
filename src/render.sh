#!/usr/bin/env bash
# sidoc-render: Render a Markdown file from original/ into EPUB and PDF in rendered/.
# Usage: sidoc-render <input.md> [original_dir] [rendered_dir] [config_dir]

set -euo pipefail

SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"
# Support invocation from both bin/sidoc-render and src/render.sh
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_DIR="$PROJECT_ROOT/src"

if [[ "${1:-}" == "-v" || "${1:-}" == "--version" ]]; then
  VERSION="0.1.0"
  if [[ -f "$PROJECT_ROOT/VERSION" ]]; then
    VERSION="$(tr -d '[:space:]' < "$PROJECT_ROOT/VERSION")"
  fi
  echo "sidoc-render $VERSION"
  exit 0
fi

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <input.md> [original_dir] [rendered_dir] [config_dir]" >&2
  exit 2
fi

INPUT_MD="$(readlink -f "$1")"
ORIGINAL_DIR="$(readlink -f "${2:-$PROJECT_ROOT/original}")"
RENDERED_DIR="$(readlink -f "${3:-$PROJECT_ROOT/rendered}")"
CONFIG_DIR="$(readlink -f "${4:-$PROJECT_ROOT/config}")"

if [[ ! -f "$INPUT_MD" ]]; then
  echo "[sidoc-render] Error: input file not found: $INPUT_MD" >&2
  exit 1
fi

# Compute relative path from ORIGINAL_DIR (or fallback to basename)
case "$INPUT_MD" in
  "$ORIGINAL_DIR"/*)
    REL_PATH="${INPUT_MD#"$ORIGINAL_DIR"/}"
    ;;
  *)
    REL_PATH="$(basename "$INPUT_MD")"
    ;;
esac

REL_STEM="${REL_PATH%.md}"
OUT_EPUB="$RENDERED_DIR/${REL_STEM}.epub"
OUT_PDF="$RENDERED_DIR/${REL_STEM}.pdf"
OUT_DIR="$(dirname "$OUT_EPUB")"
mkdir -p "$OUT_DIR"

# Load optional math rendering settings
if [[ -f "$CONFIG_DIR/math.env" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$CONFIG_DIR/math.env"
  set +a
fi

export SIDOC_SRC_DIR="$SRC_DIR"
export SIDOC_MATH_CACHE="${SIDOC_MATH_CACHE:-$PROJECT_ROOT/.cache/math}"
mkdir -p "$SIDOC_MATH_CACHE"

# Optional per-file sidecar configurations next to the .md file
INPUT_STEM="${INPUT_MD%.md}"
SIDECAR_COMMON="${INPUT_STEM}.yaml"
SIDECAR_PDF="${INPUT_STEM}.pdf.yaml"
SIDECAR_EPUB="${INPUT_STEM}.epub.yaml"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sidoc-render.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

TMP_EPUB="$TMP_DIR/output.epub"
TMP_PDF="$TMP_DIR/output.pdf"

# Run pandoc from PROJECT_ROOT so relative config paths (e.g. config/header.tex) resolve cleanly
cd "$PROJECT_ROOT"

status=0

# --- 1. Render EPUB ---
EPUB_ARGS=(
  --from=markdown+raw_html+tex_math_dollars+yaml_metadata_block
  --lua-filter="$SRC_DIR/math_to_img.lua"
  --resource-path="$(dirname "$INPUT_MD"):$PROJECT_ROOT:$SIDOC_MATH_CACHE"
)
if [[ -f "$CONFIG_DIR/epub.yaml" ]]; then
  EPUB_ARGS+=(--defaults="$CONFIG_DIR/epub.yaml")
fi
if [[ -f "$SIDECAR_EPUB" ]]; then
  EPUB_ARGS+=(--defaults="$SIDECAR_EPUB")
fi
if [[ -f "$CONFIG_DIR/metadata.yaml" ]]; then
  EPUB_ARGS+=(--metadata-file="$CONFIG_DIR/metadata.yaml")
fi
if [[ -f "$SIDECAR_COMMON" ]]; then
  EPUB_ARGS+=(--metadata-file="$SIDECAR_COMMON")
fi

echo "[sidoc-render] EPUB: $REL_PATH -> ${REL_STEM}.epub"
if pandoc "${EPUB_ARGS[@]}" "$INPUT_MD" -o "$TMP_EPUB"; then
  mv -f "$TMP_EPUB" "$OUT_EPUB"
else
  echo "[sidoc-render] ERROR: EPUB rendering failed for $REL_PATH" >&2
  status=1
fi

# --- 2. Render PDF ---
PDF_ARGS=(
  --from=markdown+raw_html+tex_math_dollars+yaml_metadata_block
  --lua-filter="$SRC_DIR/mathml_to_tex.lua"
  --resource-path="$(dirname "$INPUT_MD"):$PROJECT_ROOT"
)
if [[ -f "$CONFIG_DIR/pdf.yaml" ]]; then
  PDF_ARGS+=(--defaults="$CONFIG_DIR/pdf.yaml")
fi
if [[ -f "$SIDECAR_PDF" ]]; then
  PDF_ARGS+=(--defaults="$SIDECAR_PDF")
fi
if [[ -f "$CONFIG_DIR/metadata.yaml" ]]; then
  PDF_ARGS+=(--metadata-file="$CONFIG_DIR/metadata.yaml")
fi
if [[ -f "$SIDECAR_COMMON" ]]; then
  PDF_ARGS+=(--metadata-file="$SIDECAR_COMMON")
fi

echo "[sidoc-render] PDF:  $REL_PATH -> ${REL_STEM}.pdf"
if pandoc "${PDF_ARGS[@]}" "$INPUT_MD" -o "$TMP_PDF"; then
  mv -f "$TMP_PDF" "$OUT_PDF"
else
  echo "[sidoc-render] ERROR: PDF rendering failed for $REL_PATH" >&2
  status=1
fi

exit "$status"
