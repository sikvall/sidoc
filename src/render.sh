#!/usr/bin/env bash
# sidoc-render: Render a Markdown file or a multi-chapter book (book.yaml)
# from original/ into EPUB and/or PDF in rendered/.
# Usage: sidoc-render <input.md | book.yaml | book_dir> [original_dir] [rendered_dir] [config_dir]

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
  echo "Usage: $0 <input.md | book.yaml | book_dir> [original_dir] [rendered_dir] [config_dir]" >&2
  exit 2
fi

RAW_INPUT="$(readlink -f "$1")"
ORIGINAL_DIR="$(readlink -f "${2:-$PROJECT_ROOT/original}")"
RENDERED_DIR="$(readlink -f "${3:-$PROJECT_ROOT/rendered}")"
CONFIG_DIR="$(readlink -f "${4:-$PROJECT_ROOT/config}")"

if [[ ! -e "$RAW_INPUT" ]]; then
  echo "[sidoc-render] Error: input not found: $RAW_INPUT" >&2
  exit 1
fi

# Detect whether the input is a book directory, a book.yaml manifest, or a file
# inside a book directory (any ancestor under ORIGINAL_DIR containing book.yaml).
BOOK_YAML=""
if [[ -d "$RAW_INPUT" && -f "$RAW_INPUT/book.yaml" ]]; then
  BOOK_YAML="$RAW_INPUT/book.yaml"
elif [[ -f "$RAW_INPUT" && "$(basename "$RAW_INPUT")" == "book.yaml" ]]; then
  BOOK_YAML="$RAW_INPUT"
elif [[ -f "$RAW_INPUT" ]]; then
  cur_dir="$(dirname "$RAW_INPUT")"
  while [[ "$cur_dir" == "$ORIGINAL_DIR"/* ]]; do
    if [[ -f "$cur_dir/book.yaml" ]]; then
      BOOK_YAML="$cur_dir/book.yaml"
      break
    fi
    parent="$(dirname "$cur_dir")"
    [[ "$parent" == "$cur_dir" ]] && break
    cur_dir="$parent"
  done
fi

# Load optional math/diagram rendering settings
if [[ -f "$CONFIG_DIR/math.env" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$CONFIG_DIR/math.env"
  set +a
fi

export SIDOC_SRC_DIR="$SRC_DIR"
export SIDOC_MATH_CACHE="${SIDOC_MATH_CACHE:-$PROJECT_ROOT/.cache/math}"
export SIDOC_DIAGRAM_CACHE="${SIDOC_DIAGRAM_CACHE:-$PROJECT_ROOT/.cache/diagrams}"
mkdir -p "$SIDOC_MATH_CACHE" "$SIDOC_DIAGRAM_CACHE"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sidoc-render.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

ERR_LOG="$TMP_DIR/errors.log"
STEP_ERR="$TMP_DIR/step.err"

write_err_and_exit() {
  local err_file="$1"
  local msg="$2"
  echo "$msg" >&2
  if [[ -n "$err_file" ]]; then
    mkdir -p "$(dirname "$err_file")"
    {
      echo "=== sidoc-render error ($(date '+%Y-%m-%d %H:%M:%S')) ==="
      echo "$msg"
    } > "$err_file"
  fi
  exit 1
}

INPUT_FILES=()
EXTRA_RESOURCE_PATHS=()
PANDOC_EXTRA_ARGS=()
FRONTMATTER_FILE=""

if [[ -n "$BOOK_YAML" ]]; then
  # --- Multi-chapter book mode (book.yaml) ---
  BOOK_DIR="$(dirname "$BOOK_YAML")"
  SIDECAR_COMMON="$BOOK_YAML"
  SIDECAR_PDF="$BOOK_DIR/book.pdf.yaml"
  SIDECAR_EPUB="$BOOK_DIR/book.epub.yaml"

  # Compute preliminary output stem for error logging
  case "$BOOK_DIR" in
    "$ORIGINAL_DIR"/*)
      REL_BOOK_DIR="${BOOK_DIR#"$ORIGINAL_DIR"/}"
      ;;
    *)
      REL_BOOK_DIR="$(basename "$BOOK_DIR")"
      ;;
  esac
  OUT_ERR="$RENDERED_DIR/${REL_BOOK_DIR}.err"

  # Parse optional `output:` and `chapters:` from book.yaml via Python 3 (stdlib only)
  BOOK_INFO="$(python3 - "$BOOK_YAML" "$BOOK_DIR" <<'PY'
import os, re, sys
from pathlib import Path

yaml_path = Path(sys.argv[1])
book_dir = Path(sys.argv[2])

output_name = ""
chapters = []
in_chapters = False

def strip_comment(val: str) -> str:
    in_single = False
    in_double = False
    for i, ch in enumerate(val):
        if ch == "'" and not in_double:
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif ch == "#" and not in_single and not in_double:
            return val[:i].strip()
    return val.strip()

def unquote(val: str) -> str:
    val = strip_comment(val)
    if len(val) >= 2 and ((val[0] == '"' and val[-1] == '"') or (val[0] == "'" and val[-1] == "'")):
        return val[1:-1]
    return val

for raw_line in yaml_path.read_text(encoding="utf-8").splitlines():
    stripped = raw_line.strip()
    if not stripped or stripped.startswith("#"):
        continue
    if in_chapters:
        m_item = re.match(r"^\s*-\s+(.+)$", raw_line)
        if m_item:
            item = unquote(m_item.group(1))
            if item:
                chapters.append(item)
            continue
        if not raw_line[0].isspace():
            in_chapters = False
    m_out = re.match(r"^output\s*:\s*(.+)$", raw_line)
    if m_out:
        out_val = unquote(m_out.group(1))
        for ext in (".epub", ".pdf"):
            if out_val.endswith(ext):
                out_val = out_val[: -len(ext)]
        output_name = out_val
        continue
    m_ch_inline = re.match(r"^chapters\s*:\s*\[(.*)\]\s*(?:#.*)?$", raw_line)
    if m_ch_inline:
        for part in m_ch_inline.group(1).split(","):
            item = unquote(part)
            if item:
                chapters.append(item)
        continue
    if re.match(r"^chapters\s*:\s*(?:#.*)?$", raw_line):
        in_chapters = True
        continue

if not chapters:
    # Auto-discover all .md files recursively inside book_dir in sorted order
    found = []
    for root, dirs, files in os.walk(book_dir):
        dirs[:] = sorted(d for d in dirs if not d.startswith("."))
        for fname in sorted(files):
            if fname.startswith(".") or not fname.endswith(".md"):
                continue
            rel = os.path.relpath(os.path.join(root, fname), book_dir)
            found.append(rel)
    chapters = sorted(found)

print(f"OUTPUT\t{output_name}")
for ch in chapters:
    print(f"CHAPTER\t{ch}")
PY
)"

  CUSTOM_OUTPUT=""
  while IFS=$'\t' read -r tag val; do
    case "$tag" in
      OUTPUT)
        CUSTOM_OUTPUT="$val"
        ;;
      CHAPTER)
        [[ -z "$val" ]] && continue
        ch_path="$BOOK_DIR/$val"
        if [[ ! -f "$ch_path" ]]; then
          write_err_and_exit "$OUT_ERR" "[sidoc-render] Error: chapter file not found: $ch_path (from $BOOK_YAML)"
        fi
        INPUT_FILES+=("$ch_path")
        EXTRA_RESOURCE_PATHS+=("$(dirname "$ch_path")")
        ;;
    esac
  done <<< "$BOOK_INFO"

  if [[ -n "$CUSTOM_OUTPUT" ]]; then
    REL_PARENT="$(dirname "$REL_BOOK_DIR")"
    if [[ "$REL_PARENT" == "." ]]; then
      REL_STEM="$CUSTOM_OUTPUT"
    else
      REL_STEM="$REL_PARENT/$CUSTOM_OUTPUT"
    fi
  else
    REL_STEM="$REL_BOOK_DIR"
  fi
  OUT_ERR="$RENDERED_DIR/${REL_STEM}.err"

  if [[ ${#INPUT_FILES[@]} -eq 0 ]]; then
    write_err_and_exit "$OUT_ERR" "[sidoc-render] Error: no Markdown chapter files found for $BOOK_YAML"
  fi

  REL_LABEL="${REL_BOOK_DIR}/book.yaml (${#INPUT_FILES[@]} chapters)"
  EXTRA_RESOURCE_PATHS+=("$BOOK_DIR")
else
  # --- Single-file mode (1-to-1) ---
  INPUT_MD="$RAW_INPUT"
  if [[ ! -f "$INPUT_MD" ]]; then
    echo "[sidoc-render] Error: input file not found: $INPUT_MD" >&2
    exit 1
  fi

  case "$INPUT_MD" in
    "$ORIGINAL_DIR"/*)
      REL_PATH="${INPUT_MD#"$ORIGINAL_DIR"/}"
      ;;
    *)
      REL_PATH="$(basename "$INPUT_MD")"
      ;;
  esac

  REL_STEM="${REL_PATH%.md}"
  REL_LABEL="$REL_PATH"
  INPUT_FILES+=("$INPUT_MD")
  EXTRA_RESOURCE_PATHS+=("$(dirname "$INPUT_MD")")
  FRONTMATTER_FILE="$INPUT_MD"

  INPUT_STEM="${INPUT_MD%.md}"
  SIDECAR_COMMON="${INPUT_STEM}.yaml"
  SIDECAR_PDF="${INPUT_STEM}.pdf.yaml"
  SIDECAR_EPUB="${INPUT_STEM}.epub.yaml"
fi

OUT_EPUB="$RENDERED_DIR/${REL_STEM}.epub"
OUT_PDF="$RENDERED_DIR/${REL_STEM}.pdf"
OUT_ERR="$RENDERED_DIR/${REL_STEM}.err"
OUT_DIR="$(dirname "$OUT_EPUB")"
mkdir -p "$OUT_DIR"

# Resolve selectable output formats (`formats:` in frontmatter > sidecar/book.yaml > config/metadata.yaml)
# Default when unset: both epub and pdf.
FORMAT_RESULT="$(python3 - "$CONFIG_DIR/metadata.yaml" "$SIDECAR_COMMON" "$FRONTMATTER_FILE" <<'PY'
import re, sys
from pathlib import Path

def strip_comment(val: str) -> str:
    in_s = in_d = False
    for i, ch in enumerate(val):
        if ch == "'" and not in_d:
            in_s = not in_s
        elif ch == '"' and not in_s:
            in_d = not in_d
        elif ch == "#" and not in_s and not in_d:
            return val[:i].strip()
    return val.strip()

def unquote(val: str) -> str:
    val = strip_comment(val)
    if len(val) >= 2 and ((val[0] == '"' and val[-1] == '"') or (val[0] == "'" and val[-1] == "'")):
        return val[1:-1]
    return val

def extract_yaml_lines(path_str: str, is_markdown: bool):
    if not path_str:
        return None
    p = Path(path_str)
    if not p.is_file():
        return None
    lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
    if not is_markdown:
        return lines
    # Extract leading YAML frontmatter block between --- and --- / ...
    if not lines or lines[0].strip() != "---":
        return None
    fm = []
    for line in lines[1:]:
        s = line.strip()
        if s in ("---", "..."):
            return fm
        fm.append(line)
    return None

def parse_formats(lines):
    if not lines:
        return None
    found = None
    in_list = False
    for raw in lines:
        s = raw.strip()
        if not s or s.startswith("#"):
            continue
        if in_list:
            m = re.match(r"^\s*-\s+(.+)$", raw)
            if m:
                item = unquote(m.group(1)).lower()
                if item:
                    found.append(item)
                continue
            if not raw[0].isspace():
                in_list = False
        m_inline = re.match(r"^formats\s*:\s*\[(.*)\]\s*(?:#.*)?$", raw)
        if m_inline:
            found = [unquote(x).lower() for x in m_inline.group(1).split(",") if unquote(x)]
            continue
        m_block = re.match(r"^formats\s*:\s*(?:#.*)?$", raw)
        if m_block:
            found = []
            in_list = True
            continue
        m_scalar = re.match(r"^formats\s*:\s*(.+)$", raw)
        if m_scalar:
            val = unquote(m_scalar.group(1)).lower()
            found = [val] if val else []
            continue
    return found

chosen = None
for path_str, is_md in ((sys.argv[1], False), (sys.argv[2], False), (sys.argv[3], True)):
    res = parse_formats(extract_yaml_lines(path_str, is_md))
    if res is not None:
        chosen = res

if chosen is None:
    chosen = ["epub", "pdf"]

valid = {"epub", "pdf"}
invalid = [f for f in chosen if f not in valid]
if invalid:
    print("INVALID\t" + ",".join(invalid))
elif not chosen:
    print("INVALID\t(empty)")
else:
    print("OK\t" + ",".join(dict.fromkeys(chosen)))
PY
)"

IFS=$'\t' read -r FMT_STATUS FMT_LIST <<< "$FORMAT_RESULT"
if [[ "$FMT_STATUS" != "OK" ]]; then
  write_err_and_exit "$OUT_ERR" "[sidoc-render] Error: invalid 'formats' setting ($FMT_LIST). Allowed values: epub, pdf."
fi

WANT_EPUB=0
WANT_PDF=0
[[ ",$FMT_LIST," == *",epub,"* ]] && WANT_EPUB=1
[[ ",$FMT_LIST," == *",pdf,"* ]] && WANT_PDF=1

# Deduplicate resource paths
RESOURCE_PATH=""
declare -A SEEN_RP=()
for rp in "${EXTRA_RESOURCE_PATHS[@]}" "$PROJECT_ROOT" "$SIDOC_DIAGRAM_CACHE"; do
  if [[ -n "$rp" && -z "${SEEN_RP[$rp]:-}" ]]; then
    SEEN_RP["$rp"]=1
    RESOURCE_PATH="${RESOURCE_PATH:+${RESOURCE_PATH}:}$rp"
  fi
done
EPUB_RESOURCE_PATH="${RESOURCE_PATH}:${SIDOC_MATH_CACHE}"

TMP_EPUB="$TMP_DIR/output.epub"
TMP_PDF="$TMP_DIR/output.pdf"

# Prepare source tracking for src/md_links.lua (intra-book & cross-doc .md links)
PANDOC_INPUTS=()
SIDOC_BOOK_FILES_LIST=""
idx=0
for f in "${INPUT_FILES[@]}"; do
  canon_f="$(readlink -f "$f")"
  SIDOC_BOOK_FILES_LIST="${SIDOC_BOOK_FILES_LIST}${SIDOC_BOOK_FILES_LIST:+$'\n'}${canon_f}"
  if [[ ${#INPUT_FILES[@]} -gt 1 ]]; then
    marker_file="$TMP_DIR/src_marker_${idx}.md"
    printf '<!-- SIDOC_SRC:%s -->\n' "$canon_f" > "$marker_file"
    PANDOC_INPUTS+=("$marker_file" "$f")
  else
    PANDOC_INPUTS+=("$f")
  fi
  idx=$((idx + 1))
done

export SIDOC_ORIGINAL_DIR="$ORIGINAL_DIR"
export SIDOC_RENDERED_DIR="$RENDERED_DIR"
export SIDOC_CURRENT_INPUT="$(readlink -f "${INPUT_FILES[0]}")"
export SIDOC_BOOK_FILES="$SIDOC_BOOK_FILES_LIST"

# Run pandoc from PROJECT_ROOT so relative config paths (e.g. config/header.tex) resolve cleanly
cd "$PROJECT_ROOT"

status=0

# --- 1. Render EPUB ---
if [[ "$WANT_EPUB" -eq 1 ]]; then
  EPUB_ARGS=(
    --from=markdown+raw_html+tex_math_dollars+yaml_metadata_block+autolink_bare_uris
    --lua-filter="$SRC_DIR/md_links.lua"
    --lua-filter="$SRC_DIR/diagram_to_img.lua"
    --lua-filter="$SRC_DIR/math_to_img.lua"
    --resource-path="$EPUB_RESOURCE_PATH"
    "${PANDOC_EXTRA_ARGS[@]}"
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

  echo "[sidoc-render] EPUB: $REL_LABEL -> ${REL_STEM}.epub"
  : > "$STEP_ERR"
  if SIDOC_OUTPUT_FILE="$OUT_EPUB" pandoc "${EPUB_ARGS[@]}" "${PANDOC_INPUTS[@]}" -o "$TMP_EPUB" 2>"$STEP_ERR"; then
    if [[ -s "$STEP_ERR" ]]; then
      cat "$STEP_ERR" >&2
    fi
    mv -f "$TMP_EPUB" "$OUT_EPUB"
  else
    echo "[sidoc-render] ERROR: EPUB rendering failed for $REL_LABEL" >&2
    cat "$STEP_ERR" >&2
    {
      echo "=== EPUB rendering failed: $REL_LABEL ($(date '+%Y-%m-%d %H:%M:%S')) ==="
      cat "$STEP_ERR"
      echo ""
    } >> "$ERR_LOG"
    status=1
  fi
fi

# --- 2. Render PDF ---
if [[ "$WANT_PDF" -eq 1 ]]; then
  PDF_ARGS=(
    --from=markdown+raw_html+tex_math_dollars+yaml_metadata_block+autolink_bare_uris
    --lua-filter="$SRC_DIR/md_links.lua"
    --lua-filter="$SRC_DIR/diagram_to_img.lua"
    --lua-filter="$SRC_DIR/mathml_to_tex.lua"
    --resource-path="$RESOURCE_PATH"
    "${PANDOC_EXTRA_ARGS[@]}"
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

  echo "[sidoc-render] PDF:  $REL_LABEL -> ${REL_STEM}.pdf"
  : > "$STEP_ERR"
  if SIDOC_OUTPUT_FILE="$OUT_PDF" pandoc "${PDF_ARGS[@]}" "${PANDOC_INPUTS[@]}" -o "$TMP_PDF" 2>"$STEP_ERR"; then
    if [[ -s "$STEP_ERR" ]]; then
      cat "$STEP_ERR" >&2
    fi
    mv -f "$TMP_PDF" "$OUT_PDF"
  else
    echo "[sidoc-render] ERROR: PDF rendering failed for $REL_LABEL" >&2
    cat "$STEP_ERR" >&2
    {
      echo "=== PDF rendering failed: $REL_LABEL ($(date '+%Y-%m-%d %H:%M:%S')) ==="
      cat "$STEP_ERR"
      echo ""
    } >> "$ERR_LOG"
    status=1
  fi
fi

# Manage <name>.err error log in rendered/
if [[ "$status" -eq 0 ]]; then
  rm -f "$OUT_ERR"
else
  mv -f "$ERR_LOG" "$OUT_ERR"
fi

exit "$status"
