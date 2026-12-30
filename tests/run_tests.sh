#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PASS=0
FAIL=0

ok() {
  echo "  [OK] $1"
  PASS=$((PASS + 1))
}

fail() {
  echo "  [FAIL] $1" >&2
  FAIL=$((FAIL + 1))
}

echo "=== 1. Unit tests: mathml2tex.py ==="
python3 - <<'PY'
import sys
sys.path.insert(0, "src")
from mathml2tex import mathml_to_tex

cases = [
    (
        '<math><mrow><msup><mi>a</mi><mn>2</mn></msup><mo>+</mo><msup><mi>b</mi><mn>2</mn></msup><mo>=</mo><msup><mi>c</mi><mn>2</mn></msup></mrow></math>',
        ['{a}^{2}', '+', '{b}^{2}', '=', '{c}^{2}'],
    ),
    (
        '<math><mfrac><mrow><mo>-</mo><mi>b</mi><mo>&#x00B1;</mo><msqrt><mrow><msup><mi>b</mi><mn>2</mn></msup><mo>-</mo><mn>4</mn><mi>a</mi><mi>c</mi></mrow></msqrt></mrow><mrow><mn>2</mn><mi>a</mi></mrow></mfrac></math>',
        [r'\frac{', r'\pm', r'\sqrt{'],
    ),
    (
        '<math><munderover><mo>&#x2211;</mo><mrow><mi>i</mi><mo>=</mo><mn>1</mn></mrow><mi>&#x221E;</mi></munderover><mfrac><mn>1</mn><msup><mi>i</mi><mn>2</mn></msup></mfrac></math>',
        [r'\sum', r'\infty', r'\frac{1}{{i}^{2}}'],
    ),
    (
        '<math><mtable><mtr><mtd><mi>&#x03B1;</mi></mtd><mtd><mi>&#x03B2;</mi></mtd></mtr><mtr><mtd><mn>0</mn></mtd><mtd><mn>1</mn></mtd></mtr></mtable></math>',
        [r'\begin{matrix}', r'\alpha', r'\beta', r'\end{matrix}'],
    ),
]

for xml, expected_parts in cases:
    tex = mathml_to_tex(xml)
    for part in expected_parts:
        assert part in tex, f"Expected {part!r} in {tex!r}"
print("All mathml2tex unit tests passed.")
PY
ok "mathml2tex.py unit tests"

echo "=== 2. Direct render: original/example.md -> EPUB & PDF ==="
./bin/sidoc-render original/example.md

if [[ -s rendered/example.epub ]]; then
  ok "rendered/example.epub exists and is non-empty"
else
  fail "rendered/example.epub missing or empty"
fi

if [[ -s rendered/example.pdf ]]; then
  ok "rendered/example.pdf exists and is non-empty"
else
  fail "rendered/example.pdf missing or empty"
fi

# Inspect EPUB contents using Python zipfile
python3 - <<'PY'
import zipfile

with zipfile.ZipFile("rendered/example.epub", "r") as zf:
    names = zf.namelist()
    pngs = [n for n in names if n.endswith(".png")]
    assert len(pngs) >= 6, f"Expected >= 6 rendered math PNGs in EPUB, found {len(pngs)}: {pngs}"

    opf = [n for n in names if n.endswith(".opf")][0]
    opf_text = zf.read(opf).decode("utf-8")
    assert "Anders Sikvall" in opf_text, "Author missing from EPUB OPF metadata"
    assert "<dc:language>sv</dc:language>" in opf_text, "Swedish language tag missing from EPUB OPF"

    xhtmls = [n for n in names if n.endswith(".xhtml") and "nav" not in n]
    combined = "\n".join(zf.read(n).decode("utf-8") for n in xhtmls)
    assert "math-inline" in combined, "Expected math-inline images in EPUB"
    assert "math-display" in combined, "Expected math-display images in EPUB"
    assert "<math" not in combined, "Found unrendered raw <math> tag in EPUB XHTML!"
    print(f"EPUB verified: {len(pngs)} embedded PNG math images, valid metadata, no raw <math>.")
PY
ok "EPUB structure, embedded PNG math, and metadata verified"

# Verify PDF magic header
if head -c 5 rendered/example.pdf | grep -q "%PDF-"; then
  ok "rendered/example.pdf has valid %PDF- header"
else
  fail "rendered/example.pdf is not a valid PDF"
fi

echo "=== 3. Per-file config & English language override ==="
TMP_EN_MD="original/_test_en_override.md"
TMP_EN_YAML="original/_test_en_override.yaml"
trap 'rm -f "$TMP_EN_MD" "$TMP_EN_YAML" rendered/_test_en_override.epub rendered/_test_en_override.pdf' EXIT

cat > "$TMP_EN_YAML" <<'YAML'
author: "Jane Doe"
lang: en
YAML

cat > "$TMP_EN_MD" <<'MD'
---
title: "English Sidecar Test"
---

# Overview

Inline math $\alpha + \beta = \gamma$ and MathML:
<math xmlns="http://www.w3.org/1998/Math/MathML"><mfrac><mn>1</mn><mn>2</mn></mfrac></math>.
MD

./bin/sidoc-render "$TMP_EN_MD"
python3 - <<'PY'
import zipfile
with zipfile.ZipFile("rendered/_test_en_override.epub", "r") as zf:
    opf = [n for n in zf.namelist() if n.endswith(".opf")][0]
    opf_text = zf.read(opf).decode("utf-8")
    assert "Jane Doe" in opf_text, "Sidecar author missing"
    assert "<dc:language>en</dc:language>" in opf_text, "Sidecar lang=en missing"
PY
if head -c 5 rendered/_test_en_override.pdf | grep -q "%PDF-"; then
  ok "Per-file sidecar config & lang=en verified (EPUB + PDF)"
else
  fail "Per-file PDF generation failed"
fi
rm -f "$TMP_EN_MD" "$TMP_EN_YAML" rendered/_test_en_override.epub rendered/_test_en_override.pdf

echo "=== 4. Multi-chapter book render: original/example-book/book.yaml ==="
./bin/sidoc-render original/example-book/book.yaml

if [[ -s rendered/example-book.epub && -s rendered/example-book.pdf ]]; then
  ok "rendered/example-book.{epub,pdf} created from book.yaml"
else
  fail "rendered/example-book.{epub,pdf} missing or empty"
fi

python3 - <<'PY'
import zipfile

with zipfile.ZipFile("rendered/example-book.epub", "r") as zf:
    nav = zf.read("EPUB/nav.xhtml").decode("utf-8")
    assert "Inledning" in nav, "Chapter 1 missing from book TOC"
    assert "Kapitelstruktur" in nav, "Chapter 2 missing from book TOC"
    assert "Bilaga i underkatalog" in nav, "Chapter 3 (subdirectory) missing from book TOC"
    assert "section-header-number" in nav, "Section numbers missing from book TOC"
    title_page = zf.read("EPUB/text/title_page.xhtml").decode("utf-8")
    assert "Sidoc Exempelbok" in title_page, "Book title missing from EPUB title page"
PY
if head -c 5 rendered/example-book.pdf | grep -q "%PDF-"; then
  ok "Multi-chapter book EPUB (TOC, chapters, title page) and PDF verified"
else
  fail "rendered/example-book.pdf is not a valid PDF"
fi

echo "=== 5. Selectable formats, .err error log, and Graphviz diagrams ==="
TMP_FMT_MD="original/_test_pdf_only.md"
TMP_ERR_MD="original/_test_err_log.md"
TMP_DIAG_MD="original/_test_diagram.md"

cleanup_extra() {
  rm -f "$TMP_FMT_MD" "rendered/_test_pdf_only.pdf" "rendered/_test_pdf_only.epub" "rendered/_test_pdf_only.err" \
        "$TMP_ERR_MD" "rendered/_test_err_log.pdf" "rendered/_test_err_log.epub" "rendered/_test_err_log.err" \
        "$TMP_DIAG_MD" "rendered/_test_diagram.pdf" "rendered/_test_diagram.epub" "rendered/_test_diagram.err"
}
trap cleanup_extra EXIT

# 5a. formats: [pdf] skips EPUB and renders only PDF
cat > "$TMP_FMT_MD" <<'MD'
---
title: "PDF Only Test"
formats: [pdf]
---

# Bara PDF

Detta dokument ska bara bli PDF.
MD
rm -f rendered/_test_pdf_only.epub rendered/_test_pdf_only.pdf
./bin/sidoc-render "$TMP_FMT_MD"
if [[ -s rendered/_test_pdf_only.pdf && ! -e rendered/_test_pdf_only.epub ]]; then
  ok "Selectable formats: [pdf] generated only PDF and skipped EPUB"
else
  fail "Selectable formats: [pdf] did not behave as expected"
fi

# 5b. .err file created on render error and removed on subsequent success
cat > "$TMP_ERR_MD" <<'MD'
---
title: "Error Log Test"
formats: [pdf]
---

# Trasig LaTeX

\detta_kommando_finns_inte_i_latex
MD
if ./bin/sidoc-render "$TMP_ERR_MD" 2>/dev/null; then
  fail "Expected broken LaTeX document to fail"
else
  if [[ -s rendered/_test_err_log.err ]]; then
    ok "Error log rendered/_test_err_log.err created on render failure"
  else
    fail "Expected non-empty rendered/_test_err_log.err on failure"
  fi
fi

# Fix the file and re-render -> .err should be removed automatically
cat > "$TMP_ERR_MD" <<'MD'
---
title: "Error Log Test"
formats: [pdf]
---

# Fixad LaTeX

Nu fungerar dokumentet igen.
MD
./bin/sidoc-render "$TMP_ERR_MD"
if [[ -s rendered/_test_err_log.pdf && ! -e rendered/_test_err_log.err ]]; then
  ok "Error log rendered/_test_err_log.err automatically removed after successful render"
else
  fail "Error log was not removed after successful render"
fi

# 5c. Graphviz dot diagram rendered into both EPUB (PNG) and PDF (vector PDF)
cat > "$TMP_DIAG_MD" <<'MD'
---
title: "Diagram Test"
---

# Arkitektur

```dot {caption="Pipeline"}
digraph G {
  rankdir=LR;
  Markdown -> Pandoc -> Output;
}
```
MD
./bin/sidoc-render "$TMP_DIAG_MD"
python3 - <<'PY'
import zipfile
with zipfile.ZipFile("rendered/_test_diagram.epub", "r") as zf:
    pngs = [n for n in zf.namelist() if n.endswith(".png")]
    assert len(pngs) >= 1, f"Expected rendered diagram PNG in EPUB, found {pngs}"
    xhtmls = [n for n in zf.namelist() if n.endswith(".xhtml") and "nav" not in n]
    combined = "\n".join(zf.read(n).decode("utf-8") for n in xhtmls)
    assert "diagram" in combined, "Expected diagram class in EPUB XHTML"
PY
if head -c 5 rendered/_test_diagram.pdf | grep -q "%PDF-"; then
  ok "Graphviz dot diagram rendered into both EPUB (PNG) and PDF (vector)"
else
  fail "Diagram PDF generation failed"
fi
cleanup_extra

echo "=== 6. Markdown-to-Markdown links (intra-book & cross-doc) ==="
TMP_LINK_BOOK="original/_test_links_book"
TMP_LINK_STANDALONE="original/_test_links_ref.md"
TMP_LINK_UNWRAP="original/_test_links_unwrap.md"

cleanup_links() {
  rm -rf "$TMP_LINK_BOOK" "rendered/_test_links_book.epub" "rendered/_test_links_book.pdf" "rendered/_test_links_book.err" \
         "$TMP_LINK_STANDALONE" "rendered/_test_links_ref.epub" "rendered/_test_links_ref.pdf" "rendered/_test_links_ref.err" \
         "$TMP_LINK_UNWRAP" "rendered/_test_links_unwrap.epub" "rendered/_test_links_unwrap.pdf" "rendered/_test_links_unwrap.err"
}
trap cleanup_links EXIT

mkdir -p "$TMP_LINK_BOOK/sub"
cat > "$TMP_LINK_BOOK/book.yaml" <<'YAML'
title: "Link Test Book"
author: "Test Runner"
lang: en
chapters:
  - 01-intro.md
  - sub/02-details.md
  - 03-noheading.md
YAML

cat > "$TMP_LINK_BOOK/01-intro.md" <<'MD'
# Introduction {#intro}

See [Details chapter](sub/02-details.md), [Deep section](sub/02-details.md#deep),
and [Notes without heading](03-noheading.md).

Cross-doc reference to [Example doc](../example.md),
[External book](../example-book/chapters/03-bilaga.md),
[Broken target](../does-not-exist.md), and
[Remote README](https://example.com/repo/README.md).
MD

cat > "$TMP_LINK_BOOK/sub/02-details.md" <<'MD'
# Details {#details}

Back to [Introduction](../01-intro.md).

## Deep Dive {#deep}

Some deep details.
MD

cat > "$TMP_LINK_BOOK/03-noheading.md" <<'MD'
This chapter intentionally has no Markdown heading.
MD

LINK_STDERR="$(./bin/sidoc-render "$TMP_LINK_BOOK/book.yaml" 2>&1 >/dev/null || true)"
if [[ -s rendered/_test_links_book.epub && -s rendered/_test_links_book.pdf ]]; then
  ok "Link test book rendered to EPUB and PDF"
else
  fail "Link test book failed to render"
fi

if grep -q "broken Markdown link" <<< "$LINK_STDERR"; then
  ok "Warning emitted on stderr for broken local .md link"
else
  fail "Expected warning for broken local .md link, got: $LINK_STDERR"
fi

python3 - <<'PY'
import zipfile

with zipfile.ZipFile("rendered/_test_links_book.epub", "r") as zf:
    xhtmls = [n for n in zf.namelist() if n.endswith(".xhtml") and "nav" not in n]
    combined = "\n".join(zf.read(n).decode("utf-8") for n in xhtmls)

    assert "SIDOC_SRC" not in combined, "Source marker comment leaked into EPUB!"
    assert 'href="sub/02-details.md"' not in combined, "Intra-book .md link was not rewritten in EPUB"
    assert 'href="../01-intro.md"' not in combined, "Parent intra-book .md link was not rewritten in EPUB"
    assert 'href="../example.md"' not in combined, "Cross-doc .md link was not unwrapped in EPUB"
    assert 'href="../example.pdf"' not in combined, "Cross-doc .pdf link should not appear in EPUB"
    assert 'href="../does-not-exist.md"' not in combined, "Broken .md link was not unwrapped in EPUB"

    # Intra-book links must point to internal anchors
    assert "#details" in combined, "Expected internal #details link in EPUB"
    assert "#deep" in combined, "Expected internal #deep link in EPUB"
    assert "#intro" in combined, "Expected internal #intro link in EPUB"
    assert "sidoc-chapter-" in combined, "Expected fallback anchor for heading-less chapter in EPUB"

    # Cross-doc & broken link text preserved, remote URL untouched
    assert "Example doc" in combined, "Cross-doc link text should be preserved in EPUB"
    assert "External book" in combined, "External book link text should be preserved in EPUB"
    assert "Broken target" in combined, "Broken link text should be preserved in EPUB"
    assert 'href="https://example.com/repo/README.md"' in combined, "Remote .md URL should be untouched in EPUB"
PY
ok "EPUB intra-book anchors, cross-doc unwrapping, and remote URL preservation verified"

# Verify LaTeX output produced by md_links.lua for PDF mode (cross-doc -> .pdf, book -> book.pdf, unwrap mode)
python3 - <<'PY'
import os, subprocess, tempfile
from pathlib import Path

root = Path.cwd()
orig = root / "original"
rend = root / "rendered"

chapters = [
    orig / "_test_links_book/01-intro.md",
    orig / "_test_links_book/sub/02-details.md",
    orig / "_test_links_book/03-noheading.md",
]

env = os.environ.copy()
env["SIDOC_ORIGINAL_DIR"] = str(orig)
env["SIDOC_RENDERED_DIR"] = str(rend)
env["SIDOC_OUTPUT_FILE"] = str(rend / "_test_links_book.pdf")
env["SIDOC_CURRENT_INPUT"] = str(chapters[0])
env["SIDOC_BOOK_FILES"] = "\n".join(str(c) for c in chapters)

with tempfile.TemporaryDirectory() as td:
    inputs = []
    for i, ch in enumerate(chapters):
        m = Path(td) / f"m{i}.md"
        m.write_text(f"<!-- SIDOC_SRC:{ch} -->\n", encoding="utf-8")
        inputs.extend([str(m), str(ch)])

    tex = subprocess.check_output([
        "pandoc",
        "--from=markdown+raw_html+tex_math_dollars+yaml_metadata_block",
        "--lua-filter=src/md_links.lua",
        "-t", "latex",
        *inputs,
    ], env=env, text=True, stderr=subprocess.DEVNULL)

    assert r"\hyperref[details]{Details chapter}" in tex, f"Expected internal hyperref to details, got:\n{tex}"
    assert r"\hyperref[deep]{Deep section}" in tex, f"Expected internal hyperref to deep, got:\n{tex}"
    assert r"\hyperref[intro]{Introduction}" in tex, f"Expected internal hyperref back to intro, got:\n{tex}"
    assert r"\href{example.pdf}{Example doc}" in tex, f"Expected cross-doc PDF link to example.pdf, got:\n{tex}"
    assert r"\href{example-book.pdf}{External book}" in tex, f"Expected book target resolved to example-book.pdf, got:\n{tex}"
    assert r"\href{https://example.com/repo/README.md}{Remote README}" in tex, f"Expected remote URL preserved, got:\n{tex}"
    assert "does-not-exist" not in tex and "Broken target" in tex, f"Expected broken link unwrapped, got:\n{tex}"

    # Test md-links: unwrap mode in PDF
    tex_unwrap = subprocess.check_output([
        "pandoc",
        "--from=markdown+raw_html+tex_math_dollars+yaml_metadata_block",
        "--lua-filter=src/md_links.lua",
        "-M", "md-links=unwrap",
        "-t", "latex",
        *inputs,
    ], env=env, text=True, stderr=subprocess.DEVNULL)

    assert r"\hyperref[details]{Details chapter}" in tex_unwrap, "Intra-book link should remain active in unwrap mode"
    assert "example.pdf" not in tex_unwrap and "Example doc" in tex_unwrap, "Cross-doc link should unwrap in unwrap mode"
PY
ok "PDF intra-book hyperrefs, cross-doc .pdf/book.yaml resolution, and md-links=unwrap verified"
cleanup_links

echo "=== 7. End-to-end C11 daemon test (bin/sidocd -d, files + book subdir) ==="
PIDFILE="/tmp/sidocd-test-$$.pid"
LOGFILE="/tmp/sidocd-test-$$.log"
DAEMON_MD="original/_test_daemon_live.md"
DAEMON_EPUB="rendered/_test_daemon_live.epub"
DAEMON_PDF="rendered/_test_daemon_live.pdf"
DAEMON_BOOK_DIR="original/_test_daemon_book"
DAEMON_BOOK_EPUB="rendered/_test_daemon_book.epub"
DAEMON_BOOK_PDF="rendered/_test_daemon_book.pdf"

cleanup_daemon() {
  if [[ -f "$PIDFILE" ]]; then
    local pid
    pid="$(cat "$PIDFILE" 2>/dev/null || true)"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      kill -TERM "$pid" 2>/dev/null || true
      sleep 0.5
    fi
  fi
  rm -rf "$PIDFILE" "$LOGFILE" "$DAEMON_MD" "$DAEMON_EPUB" "$DAEMON_PDF" \
         "$DAEMON_BOOK_DIR" "$DAEMON_BOOK_EPUB" "$DAEMON_BOOK_PDF" "rendered/_test_daemon_book"
}
trap cleanup_daemon EXIT

./bin/sidocd -d -p "$PIDFILE" -l "$LOGFILE" --debounce 150 --no-initial

# Wait for pidfile
for _ in $(seq 1 20); do
  [[ -s "$PIDFILE" ]] && break
  sleep 0.1
done

if [[ -s "$PIDFILE" ]]; then
  DPID="$(cat "$PIDFILE")"
  if kill -0 "$DPID" 2>/dev/null; then
    ok "sidocd daemon started (PID $DPID)"
  else
    fail "sidocd PID $DPID not running"
  fi
else
  fail "sidocd did not create pidfile $PIDFILE"
fi

# Create a new Markdown file and wait for automatic background rendering
cat > "$DAEMON_MD" <<'MD'
---
title: "Daemon Live Test"
author: "Test Runner"
lang: sv
---

# Automatisk rendering

Formel: $x^2 + y^2 = r^2$.
MD

FOUND=0
for _ in $(seq 1 120); do
  if [[ -s "$DAEMON_EPUB" && -s "$DAEMON_PDF" ]]; then
    FOUND=1
    break
  fi
  sleep 0.25
done

if [[ "$FOUND" -eq 1 ]]; then
  ok "sidocd automatically rendered EPUB and PDF on file creation"
else
  echo "--- Daemon log ---" >&2
  cat "$LOGFILE" >&2 || true
  fail "Timed out waiting for sidocd to render $DAEMON_MD"
fi

# Create a book directory with a nested chapter subdirectory and verify daemon builds the combined book
mkdir -p "$DAEMON_BOOK_DIR/chapters"
cat > "$DAEMON_BOOK_DIR/chapters/01-kap.md" <<'MD'
# Kapitel i underkatalog

Test av bokbevakning i underkatalog: $\leftarrow$.
MD
cat > "$DAEMON_BOOK_DIR/book.yaml" <<'YAML'
title: "Daemon Book Test"
author: "Test Runner"
lang: sv
chapters:
  - chapters/01-kap.md
YAML

BOOK_FOUND=0
for _ in $(seq 1 120); do
  if [[ -s "$DAEMON_BOOK_EPUB" && -s "$DAEMON_BOOK_PDF" ]]; then
    BOOK_FOUND=1
    break
  fi
  sleep 0.25
done

if [[ "$BOOK_FOUND" -eq 1 && ! -e "rendered/_test_daemon_book/chapters/01-kap.epub" ]]; then
  ok "sidocd automatically rendered multi-chapter book from nested subdirectory"
else
  echo "--- Daemon log ---" >&2
  cat "$LOGFILE" >&2 || true
  fail "Timed out or rendered individual chapter instead of combined book"
fi

# Stop daemon cleanly via SIGTERM
kill -TERM "$DPID"
STOPPED=0
for _ in $(seq 1 100); do
  if ! kill -0 "$DPID" 2>/dev/null && [[ ! -f "$PIDFILE" ]]; then
    STOPPED=1
    break
  fi
  sleep 0.1
done

if [[ "$STOPPED" -eq 1 ]]; then
  ok "sidocd stopped cleanly on SIGTERM and removed pidfile"
else
  fail "sidocd did not stop cleanly or left pidfile behind"
fi

echo "=== Summary: $PASS passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]]
