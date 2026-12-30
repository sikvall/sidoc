---
title: "Sidoc – User and Configuration Manual"
subtitle: "Automated publishing from Markdown to EPUB and PDF with real-time watching, TeX math, and MathML"
author:
  - "The Sidoc Project"
date: "2026-12-30"
lang: en
keywords:
  - sidoc
  - documentation
  - configuration
  - pandoc
  - xelatex
  - epub
  - pdf
  - mathml
abstract: |
  This manual documents the architecture, installation, everyday usage, and
  especially how configurations are structured and controlled in sidoc. It
  covers the three-level configuration hierarchy, every global file in config/,
  per-document control via sidecar files and YAML frontmatter, math rendering
  environment variables, and controlling the sidocd background daemon.
---

# Overview

**sidoc** is a local, automated documentation and publishing system that
transforms Markdown source files in `original/` into ready-to-read **EPUB 3**
and **PDF** documents in `rendered/`. Every `.md` file in `original/` maps
1-to-1 to a `.epub` file and a `.pdf` file in `rendered/`, preserving
subdirectory structure (for example, `original/book/chapter1.md` becomes
`rendered/book/chapter1.epub` and `rendered/book/chapter1.pdf`).

The system consists of three main parts:

- **`bin/sidocd` (C11 background daemon):** Watches `original/` and `config/`
  in real time using Linux `inotify`, coalesces rapid saves with a debounce
  window, manages a bounded parallel job queue, and triggers background
  rendering.
- **`bin/sidoc-render` (`src/render.sh`):** Orchestrates Pandoc to generate
  both EPUB and PDF into a temporary working directory before atomically moving
  (`mv -f`) outputs into `rendered/`, ensuring existing valid outputs are never
  corrupted if a build fails.
- **Math pipeline (`src/math_to_img.lua`, `src/mathml_to_tex.lua`,
  `src/render_math.py`, `src/mathml2tex.py`):** Supports both TeX math
  (`$...$`, `$$...$$`) and raw Presentation MathML (`<math>...</math>`). For
  EPUB, formulas are rendered to transparent high-DPI PNG images with baseline
  alignment and a SHA-256 cache in `.cache/math/`. For PDF, MathML is converted
  into native Pandoc `Math` AST nodes so `xelatex` typesets all math as crisp
  vectors.

## Directory Layout

| Directory / File | Purpose |
|------------------|---------|
| `original/` | Markdown source files (`.md`) and optional per-file sidecar configurations (`.yaml`, `.pdf.yaml`, `.epub.yaml`). |
| `rendered/` | Generated `.epub` and `.pdf` files mirroring the relative path structure of `original/`. |
| `config/` | Global configuration files (`metadata.yaml`, `pdf.yaml`, `header.tex`, `epub.yaml`, `epub.css`, `math.env`). |
| `src/` | Source code for the C11 daemon, render script, Pandoc Lua filters, and Python math tools. |
| `bin/` | Compiled daemon binary (`sidocd`) and executable render wrapper (`sidoc-render`). |
| `tests/` | Automated test suite (`tests/run_tests.sh`, invoked via `make test`). |
| `.cache/math/` | Content-addressed SHA-256 cache for rendered EPUB math PNGs. |

---

# Installation, Building, and Quick Start

## Prerequisites

`sidoc` relies only on standard local Linux tools with no external network
dependencies:

- **C11 compiler and build tools:** `gcc` and `make`
- **Document converter:** `pandoc` (tested with Pandoc 3.x)
- **TeX Live:** `xelatex`, `latex`, `dvipng`, plus the packages `amsmath`,
  `amssymb`, `amsfonts`, `preview`, `microtype`, `booktabs`, `fancyhdr`, and
  `mathpazo`
- **Fonts (for the default configuration):** `TeX Gyre Pagella`,
  `TeX Gyre Pagella Math`, `Inter`, and `Fira Code`
- **Python 3:** with `lxml` and `Pillow` (`PIL`)

## Building and Testing

```bash
# Compile bin/sidocd (C11) and install bin/sidoc-render
make

# Run the full test suite (unit tests, direct render, sidecar, and daemon test)
make test

# Remove compiled binaries, object files, and .cache/
make clean
```

## Quick Start

```bash
# Render a single file manually
./bin/sidoc-render original/example.md

# Render with custom directories (all arguments after the first are optional)
./bin/sidoc-render original/example.md ./original ./rendered ./config

# Start the background daemon in the foreground (useful during development)
./bin/sidocd

# Start as a detached Unix daemon with a PID file and log file
./bin/sidocd -d -p /tmp/sidocd.pid -l /tmp/sidocd.log

# Stop the daemon gracefully (waits for active jobs and removes the PID file)
kill "$(cat /tmp/sidocd.pid)"
```

---

# Configuration and Control

The configuration model in `sidoc` is designed to be both **predictable** and
**fine-grained**. You can maintain a consistent house style for all documents
in `config/`, while allowing individual documents to override language, fonts,
margins, table of contents, LaTeX headers, or EPUB CSS without affecting any
other file.

## The Three-Level Configuration Hierarchy

Settings are applied across **three levels**, where a more specific level
always overrides a more general one:

1. **Level 1 – Global defaults (`config/`):** Apply to every document in the
   project.
2. **Level 2 – Per-document sidecar files (`original/`):** Placed in the same
   directory as `<file>.md` using the same filename stem:
   - `<file>.yaml` – shared metadata for both PDF and EPUB
   - `<file>.pdf.yaml` – Pandoc defaults for PDF only
   - `<file>.epub.yaml` – Pandoc defaults for EPUB only
3. **Level 3 – YAML frontmatter inside `<file>.md`:** Placed at the top of the
   Markdown file between `---` delimiters; has the highest priority for
   document metadata and template variables.

### Key Distinction: Pandoc Defaults vs. Metadata

To control `sidoc` effectively, it is important to understand how Pandoc
separates **defaults files** (`--defaults`) from **metadata**
(`--metadata-file` and YAML frontmatter):

- **Defaults files** (`config/pdf.yaml`, `config/epub.yaml`, `<file>.pdf.yaml`,
  `<file>.epub.yaml`) control **Pandoc CLI options**, such as `pdf-engine`,
  `to`, `standalone`, `toc`, `number-sections`, `epub-chapter-level`,
  `include-in-header`, and `css`.
- **Metadata files and frontmatter** (`config/metadata.yaml`, `<file>.yaml`,
  and YAML frontmatter in `<file>.md`) control **document metadata and template
  variables**, such as `title`, `subtitle`, `author`, `date`, `lang`,
  `abstract`, `mainfont`, `sansfont`, `monofont`, `mathfont`, `fontsize`,
  `linestretch`, `papersize`, `geometry`, `documentclass`, and link colors.

This is why global typography and language defaults live in
`config/metadata.yaml` rather than inside `config/pdf.yaml` or
`config/epub.yaml`. Keeping them in `metadata.yaml` lets both `<file>.yaml` and
YAML frontmatter override individual fields (such as `lang: en` or
`fontsize: 11pt`) without losing the rest of the global defaults.

### Exact Loading Order in `sidoc-render`

When `bin/sidoc-render` invokes Pandoc, configuration files are passed in the
following order (later files override earlier ones):

**For EPUB:**

1. `--defaults=config/epub.yaml` (if present)
2. `--defaults=<file>.epub.yaml` (if the sidecar exists)
3. `--metadata-file=config/metadata.yaml` (if present)
4. `--metadata-file=<file>.yaml` (if the sidecar exists)
5. YAML frontmatter inside `<file>.md`

**For PDF:**

1. `--defaults=config/pdf.yaml` (if present)
2. `--defaults=<file>.pdf.yaml` (if the sidecar exists)
3. `--metadata-file=config/metadata.yaml` (if present)
4. `--metadata-file=<file>.yaml` (if the sidecar exists)
5. YAML frontmatter inside `<file>.md`

> **Note on `toc` and `number-sections`:** Because `toc: true` and
> `number-sections: true` are set as Pandoc defaults in `config/pdf.yaml` and
> `config/epub.yaml`, setting `toc: false` only in YAML frontmatter will not
> disable them. To turn off the table of contents or section numbering for a
> single document, use the sidecar defaults files `<file>.pdf.yaml` and/or
> `<file>.epub.yaml` (see the recipes below).

---

## Global Configuration Files in `config/`

Any change inside `config/` is detected automatically by `sidocd` and schedules
a re-render of **all** `.md` files in `original/`.

### `config/metadata.yaml` – Global Metadata and Typography

Defines shared defaults for both PDF and EPUB. Out of the box, it configures a
classic Palatino layout on A4 paper with Swedish (`sv`) as the default
language:

| Key | Default Value | Description |
|-----|---------------|-------------|
| `lang` | `sv` | BCP-47 language tag. Controls hyphenation and localized headings in XeLaTeX, plus `dc:language`/`xml:lang` in EPUB. |
| `documentclass` | `article` | LaTeX document class for PDF (`article`, `report`, `book`, `scrartcl`, etc.). |
| `papersize` | `a4` | PDF page size (e.g. `a4`, `letter`, `a5`). |
| `fontsize` | `10pt` | Base body font size in PDF (`10pt`, `11pt`, `12pt`). |
| `linestretch` | `1.05` | Line spacing multiplier in PDF (via LaTeX `setspace`). |
| `geometry` | `["margin=2.5cm"]` | List of options passed to the LaTeX `geometry` package (e.g. `top=2.5cm`, `bottom=2.5cm`, `left=3cm`, `right=2cm`). |
| `mainfont` | `"TeX Gyre Pagella"` | Body serif font in XeLaTeX (Palatino family). |
| `sansfont` | `"Inter"` | Sans-serif font in XeLaTeX. |
| `monofont` | `"Fira Code"` | Monospace font for code blocks and inline code in XeLaTeX. |
| `mathfont` | `"TeX Gyre Pagella Math"` | OpenType math font in XeLaTeX (`unicode-math`). |
| `colorlinks` | `true` | Use colored link text instead of colored boxes in PDF. |
| `linkcolor` | `"NavyBlue"` | Color for internal links in PDF. |
| `urlcolor` | `"NavyBlue"` | Color for external URLs in PDF. |
| `toccolor` | `"NavyBlue"` | Color for table-of-contents links in PDF. |

### `config/pdf.yaml` – Global Pandoc Defaults for PDF

Controls how Pandoc invokes XeLaTeX:

```yaml
pdf-engine: xelatex
standalone: true
toc: true
number-sections: true
include-in-header:
  - config/header.tex
```

| Key | Default Value | Description |
|-----|---------------|-------------|
| `pdf-engine` | `xelatex` | LaTeX engine with native UTF-8 and OpenType font support. |
| `standalone` | `true` | Produces a complete LaTeX document with preamble and title block. |
| `toc` | `true` | Automatically generates a table of contents. |
| `number-sections` | `true` | Automatically numbers headings (`1`, `1.1`, `1.2`, etc.). |
| `include-in-header` | `["config/header.tex"]` | List of LaTeX files injected into the preamble. Paths resolve relative to the project root. |

You can add other Pandoc defaults here as well, such as `toc-depth: 3` or
`top-level-division: chapter` (useful with `documentclass: report` or `book`).

### `config/header.tex` – Customizable LaTeX Preamble

Included in every PDF build via `include-in-header` in `config/pdf.yaml`. By
default it configures:

- `\usepackage{microtype}` – optical margin alignment and subtle kerning
  improvements.
- `\usepackage{booktabs}` – publication-quality table rules.
- `\usepackage{fancyhdr}` – subtle header showing the current section
  (`\leftmark`) on the left and a centered page number (`\thepage`) in the
  footer.
- `\setlength{\parskip}{0.4em}` and `\setlength{\parindent}{0pt}` – clean
  paragraph spacing without first-line indentation.

Use this file to add custom LaTeX macros (`\newcommand`), adjust headers and
footers, load extra packages, or tune heading and table styling.

### `config/epub.yaml` – Global Pandoc Defaults for EPUB

Controls EPUB 3 generation:

```yaml
to: epub3
standalone: true
toc: true
epub-chapter-level: 2
css:
  - config/epub.css
```

| Key | Default Value | Description |
|-----|---------------|-------------|
| `to` | `epub3` | Output format (EPUB 3). |
| `standalone` | `true` | Builds a complete EPUB archive with metadata and navigation. |
| `toc` | `true` | Generates the EPUB table of contents. |
| `epub-chapter-level` | `2` | Heading level at which Pandoc splits chapters into separate XHTML files (`1` = `#` only, `2` = `#` and `##`). |
| `css` | `["config/epub.css"]` | Stylesheets embedded in the EPUB archive. |

### `config/epub.css` – EPUB Typography and Math Styling

Stylesheet controlling how EPUB readers render the document:

- **`body`**: Palatino-compatible font stack (`"TeX Gyre Pagella"`,
  `"Palatino Linotype"`, `Palatino`, `Georgia`, `serif`), `line-height: 1.45`.
- **`h1`–`h6`**: Sans-serif stack (`"Inter"`, system UI fonts) with
  `page-break-after: avoid`.
- **`code`, `pre`**: Monospace stack (`"Fira Code"`, `"DejaVu Sans Mono"`) with
  a subtle border and background for code blocks.
- **`table`, `th`, `td`, `blockquote`**: Clean borders and spacing.
- **Math classes:**
  - `img.math-inline` – inline formulas aligned with surrounding text.
  - `p.math-display-wrapper`, `div.math-display-wrapper` – centered container
    for display equations with `page-break-inside: avoid`.
  - `img.math-display` – the rendered display formula image itself.

### `config/math.env` – EPUB Math PNG Rendering Settings

`sidoc-render` sources `config/math.env` before invoking Pandoc. These
environment variables control both `src/render_math.py` and
`src/math_to_img.lua`:

| Variable | Default Value | Description |
|----------|---------------|-------------|
| `MATH_DPI` | `300` | Resolution in DPI for `dvipng`. Higher values produce sharper formulas on HiDPI displays at the cost of slightly larger PNGs. |
| `MATH_FONT_SIZE` | `10pt` | Base TeX font size (`10pt`, `11pt`, `12pt`) – should match your PDF `fontsize`. |
| `MATH_TEX_FONT` | `mathpazo` | LaTeX math font package. `mathpazo` matches Palatino (`TeX Gyre Pagella`). Leave empty for default Computer Modern. |
| `MATH_CSS_SCALE` | `0.45` | Scale factor from PNG pixels to CSS pixels (`width`, `height`, and `vertical-align` in `math_to_img.lua`). Adjust if formulas look too large or too small relative to body text in your EPUB reader. |
| `SIDOC_MATH_CACHE` | `.cache/math` | Optional environment variable (in the shell or `config/math.env`) to relocate the math PNG cache directory. |

> **Caching:** `render_math.py` hashes `(display, dpi, font_size, tex_font, tex)`
> with SHA-256. Changing `MATH_DPI`, `MATH_FONT_SIZE`, or `MATH_TEX_FONT`
> automatically creates new cache entries without needing to clear
> `.cache/math/`. Changing `MATH_CSS_SCALE` only affects the CSS dimensions
> emitted into EPUB XHTML and takes effect immediately on the next render.

---

## Per-Document Control with Sidecar Files

Inside `original/`, you can place optional YAML files alongside a Markdown file
to customize that document alone without touching `config/`. For a document at
`original/reports/q4.md`:

| Sidecar File | Passed As | Use Case |
|--------------|-----------|----------|
| `original/reports/q4.yaml` | `--metadata-file` (EPUB & PDF) | Shared metadata such as `author`, `lang`, `rights`, `mainfont`, `geometry`, `fontsize`. |
| `original/reports/q4.pdf.yaml` | `--defaults` (PDF only) | PDF-specific Pandoc options such as `toc: false`, `number-sections: false`, `toc-depth: 2`, or a custom `include-in-header`. |
| `original/reports/q4.epub.yaml` | `--defaults` (EPUB only) | EPUB-specific Pandoc options such as `toc: false`, `epub-chapter-level: 1`, `epub-cover-image`, or custom `css`. |

When `sidocd` is running, it automatically watches all three sidecar suffixes.
Saving `q4.yaml`, `q4.pdf.yaml`, or `q4.epub.yaml` triggers an automatic
re-render of `q4.md` (provided `q4.md` exists).

### Sidecar File Examples

**`original/reports/q4.yaml`** (shared metadata):

```yaml
author:
  - "Jane Doe"
  - "John Smith"
lang: en
fontsize: 11pt
linestretch: 1.15
geometry:
  - margin=2cm
```

**`original/reports/q4.pdf.yaml`** (PDF only):

```yaml
toc: false
number-sections: false
include-in-header:
  - config/header.tex
  - original/reports/extra-macros.tex
```

**`original/reports/q4.epub.yaml`** (EPUB only):

```yaml
epub-chapter-level: 1
css:
  - config/epub.css
  - original/reports/custom.css
```

> **Tip about lists in Pandoc defaults:** When a later `--defaults` file
> specifies a list such as `include-in-header` or `css`, it replaces the list
> from the global defaults file. Include `config/header.tex` or
> `config/epub.css` in the list if you want to *extend* the global style rather
> than replace it completely.

---

## YAML Frontmatter in Markdown Files

For metadata that belongs directly with the text, YAML frontmatter at the top
of the `.md` file is usually the most convenient option:

```yaml
---
title: "Project Report"
subtitle: "Analysis and Results"
author:
  - "First Last"
date: "2026-12-30"
lang: en
rights: "© 2026 First Last"
keywords:
  - report
  - analysis
abstract: |
  Short summary displayed in both PDF and EPUB.

# Optional per-document typography and layout overrides:
mainfont: "TeX Gyre Pagella"
fontsize: 11pt
linestretch: 1.15
geometry:
  - margin=2cm
---
```

---

## Language and Localization Control

Language is controlled via the `lang` key using a standard BCP-47 language tag.
It can be set globally in `config/metadata.yaml` (default: `sv`), per document
in `<file>.yaml`, or directly in YAML frontmatter.

| Language | Code | Effect in PDF (XeLaTeX) | Effect in EPUB 3 |
|----------|------|-------------------------|------------------|
| Swedish | `sv` | Swedish hyphenation, *Innehåll*, *Figur* | `<dc:language>sv</dc:language>`, `xml:lang="sv"` |
| English (US) | `en` | English hyphenation, *Contents*, *Figure* | `<dc:language>en</dc:language>`, `xml:lang="en"` |
| English (UK) | `en-GB` | British hyphenation and headings | `<dc:language>en-GB</dc:language>`, `xml:lang="en-GB"` |
| German | `de` | German hyphenation, *Inhaltsverzeichnis* | `<dc:language>de</dc:language>`, `xml:lang="de"` |
| French | `fr` | French hyphenation and spacing rules | `<dc:language>fr</dc:language>`, `xml:lang="fr"` |

---

## Practical Configuration Recipes

### Recipe 1: An English Document in a Swedish-Default Project

Keep `lang: sv` in `config/metadata.yaml` and simply add `lang: en` to the YAML
frontmatter (or `<file>.yaml`) of the English document.

### Recipe 2: A Multi-Chapter Report or Book

Create a sidecar file `original/book.yaml`:

```yaml
documentclass: report
papersize: a5
fontsize: 10pt
geometry:
  - top=2cm
  - bottom=2.2cm
  - inner=2.2cm
  - outer=1.8cm
```

And `original/book.epub.yaml`:

```yaml
epub-chapter-level: 1
```

### Recipe 3: A Short Note Without TOC or Section Numbers

Create `original/note.pdf.yaml` and `original/note.epub.yaml` containing:

```yaml
toc: false
number-sections: false
```

### Recipe 4: Adjusting EPUB Math Formula Size

Open `config/math.env` and change `MATH_CSS_SCALE` (for example, from `0.45` to
`0.40` for slightly smaller formulas, or `0.50` for larger ones). If `sidocd`
is running, it will automatically trigger a re-render.

---

# Controlling the Background Daemon (`bin/sidocd`)

The background daemon `bin/sidocd` is written in pure C11 and manages all
automatic watching and scheduling.

## Command-Line Options

| Short | Long | Default | Description |
|-------|------|---------|-------------|
| `-i <dir>` | `--input <dir>` | `./original` | Markdown source directory watched recursively. |
| `-o <dir>` | `--output <dir>` | `./rendered` | Output directory for generated `.epub` and `.pdf` files. |
| `-c <dir>` | `--config <dir>` | `./config` | Configuration directory. Changes here trigger a re-render of all `.md` files. |
| `-r <path>` | `--renderer <path>` | `./bin/sidoc-render` | Path to the render executable. |
| `-d` | `--daemon` | *(off)* | Run as a detached Unix daemon (double-`fork`, `setsid`, stdin/stdout/stderr redirection). |
| `-p <file>` | `--pidfile <file>` | `/tmp/sidocd.pid` | PID file written in daemon mode and removed on clean shutdown. |
| `-l <file>` | `--logfile <file>` | `/tmp/sidocd.log` | Log file for stdout/stderr in daemon mode. |
| `-j <N>` | `--jobs <N>` | `2` | Maximum concurrent render jobs (valid range: `1`–`32`). |
| | `--debounce <ms>` | `300` | Debounce window in milliseconds before starting a render (valid range: `0`–`60000`). |
| | `--no-initial` | *(off)* | Skip the initial scan of outdated files on startup. |
| `-h` | `--help` | | Print usage information and exit. |

## Watching, Debouncing, and Job Queue Behavior

- **Initial scan:** On startup (unless `--no-initial` is passed), `sidocd`
  recursively scans `original/` and queues any `.md` file that is missing its
  `.epub` or `.pdf` output, or whose modification time (`mtime`) is newer than
  either output.
- **Dynamic subdirectories:** Creating new subdirectories inside `original/`
  while the daemon is running automatically registers new `inotify` watches.
- **Ignored temporary files:** Editor swap and backup files are ignored
  automatically: names starting with `.` or `#`, or ending with `~`, `.swp`,
  `.tmp`, or `.part`.
- **Debouncing and race protection:** Each queued file moves through three
  states:
  - `PENDING` – waiting for the debounce window (default 300 ms). Additional
    saves push the deadline forward so rapid save bursts produce a single
    render.
  - `RUNNING` – a `sidoc-render` worker process is currently running for the
    file.
  - `DIRTY` – the file was modified again while already rendering; once the
    active render finishes, a new render is automatically scheduled.
- **Signals and graceful shutdown:** On `SIGINT` (Ctrl+C in the foreground) or
  `SIGTERM` (`kill <pid>`), the daemon stops scheduling new jobs, waits for
  running workers to finish, releases resources, and removes the PID file.

---

# Math Support (TeX and MathML)

`sidoc` supports two ways to author mathematics in the same document and
renders both seamlessly in EPUB and PDF.

## TeX Math

- **Inline:** Wrap expressions in single dollar signs, e.g. `$E = mc^2$`, which
  renders as $E = mc^2$.
- **Display (centered block):** Wrap expressions in double dollar signs:

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

## Presentation MathML

You can also embed raw Presentation MathML directly in Markdown:

- **Inline:** `<math xmlns="http://www.w3.org/1998/Math/MathML">...</math>`
  (without `display="block"`), for example:
  <math xmlns="http://www.w3.org/1998/Math/MathML"><mrow><msup><mi>a</mi><mn>2</mn></msup><mo>+</mo><msup><mi>b</mi><mn>2</mn></msup><mo>=</mo><msup><mi>c</mi><mn>2</mn></msup></mrow></math>.
- **Display:** Add `display="block"` to the `<math>` element.

`src/mathml2tex.py` supports core elements (`<mi>`, `<mn>`, `<mo>`, `<mtext>`,
`<mspace>`, `<mrow>`, `<mstyle>`, `<mpadded>`, `<semantics>`), fractions and
roots (`<mfrac>`, `<msqrt>`, `<mroot>`), scripts (`<msup>`, `<msub>`,
`<msubsup>`, `<mmultiscripts>`), over/underscripts (`<mover>`, `<munder>`,
`<munderover>`), matrices and fences (`<mtable>`, `<mtr>`, `<mtd>`,
`<mfenced>`), and Unicode-to-LaTeX mapping for Greek letters and math
operators.

---

# Testing and Troubleshooting

## Running the Test Suite

```bash
make test
```

The test suite in `tests/run_tests.sh` verifies four areas:

1. Unit tests for `src/mathml2tex.py`.
2. Direct rendering of `original/example.md` into both EPUB (checking embedded
   PNG math images, metadata, and absence of raw `<math>` tags) and PDF
   (`%PDF-` header).
3. Per-file sidecar configuration and language override (`lang: en`).
4. End-to-end test of the C11 daemon (`bin/sidocd -d`) covering live file
   creation, automatic rendering, and clean shutdown via `SIGTERM`.

## Common Troubleshooting Steps

- **Nothing happens when saving:** Verify that the file ends with `.md` (not
  e.g. `.txt` or `.md~`) and that the daemon is running. Inspect the log with
  `tail -f /tmp/sidocd.log`.
- **PDF fails while EPUB succeeds (or vice versa):** Run
  `./bin/sidoc-render original/<file>.md` directly in your terminal to see the
  exact `pandoc` or `xelatex` error. Existing valid files in `rendered/` are
  never overwritten on failure.
- **Missing font in XeLaTeX:** Check installed system fonts with `fc-list` and
  update `mainfont`, `sansfont`, `monofont`, or `mathfont` in
  `config/metadata.yaml` (or per document in `<file>.yaml`/frontmatter).
- **Math PNG looks off or stale cache suspected:** Run `rm -rf .cache/math` (or
  `make clean && make`) and re-render the document.
