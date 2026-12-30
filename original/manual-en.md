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
  This manual documents the architecture, installation, everyday usage,
  configuration, multi-chapter books (book.yaml), Markdown syntax, inline
  LaTeX, and math support in sidoc. It covers the three-level configuration
  hierarchy, every global file in config/, a complete YAML reference,
  per-document control via sidecar files and YAML frontmatter, real-time
  watching with the sidocd background daemon, plus testing and troubleshooting.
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
| `original/` | Markdown source files (`.md`), optional per-file sidecar configurations (`.yaml`, `.pdf.yaml`, `.epub.yaml`), and multi-chapter books in subdirectories containing `book.yaml` (e.g. `original/example-book/`). |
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

# Render a multi-chapter book manually (via book.yaml or the book directory)
./bin/sidoc-render original/example-book/book.yaml

# Print installed version
./bin/sidocd --version
./bin/sidoc-render --version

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
| `documentclass` | `report` | LaTeX document class for PDF (`report`, `article`, `book`, `scrartcl`, etc.). |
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
number-sections: true
epub-title-page: true
epub-chapter-level: 2
css:
  - config/epub.css
```

| Key | Default Value | Description |
|-----|---------------|-------------|
| `to` | `epub3` | Output format (EPUB 3). |
| `standalone` | `true` | Builds a complete EPUB archive with metadata and navigation. |
| `toc` | `true` | Generates the EPUB table of contents. |
| `number-sections` | `true` | Automatically numbers chapters and headings (`1`, `1.1`, `1.2`, etc.) in both body text and TOC. |
| `epub-title-page` | `true` | Generates a dedicated title page (`title_page.xhtml`) from YAML metadata (`title`, `subtitle`, `author`, `publisher`, `date`, `rights`, `abstract`). |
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
- **Title page (`section.titlepage`):** Centered book/report layout matching
  the LaTeX title page, with dedicated typography and spacing for `h1.title`,
  `p.subtitle`, `p.author`, `p.publisher`, `p.date`, `div.rights`, and a framed
  `div.abstract` block with a centered `div.abstract-title`.
- **Table of contents (`nav#toc ol`, `ol.toc`):** Sets `list-style-type: none`
  along with indentation and spacing for `span.header-section-number` /
  `span.toc-section-number`. This is important because a custom stylesheet
  replaces Pandoc's default EPUB CSS – without `list-style-type: none`, many
  EPUB readers display HTML ordered-list markers (often `1.` on multiple
  entries) alongside Pandoc's section numbers.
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

## Complete Reference of YAML Settings

Below is a comprehensive summary of the YAML settings supported in `sidoc`
(via Pandoc 3, XeLaTeX, and EPUB 3), organized by **where** each setting can be
defined.

### Where Each Type of YAML Setting Can Be Placed

| Location | Pandoc Mechanism | Applies To | Priority |
|----------|------------------|------------|----------|
| `config/pdf.yaml` | `--defaults` | PDF (global) | 1 (lowest) |
| `config/epub.yaml` | `--defaults` | EPUB (global) | 1 (lowest) |
| `config/metadata.yaml` | `--metadata-file` | PDF & EPUB (global) | 1 (lowest) |
| `<file>.pdf.yaml` (next to `.md`) | `--defaults` | PDF (per document) | 2 |
| `<file>.epub.yaml` (next to `.md`) | `--defaults` | EPUB (per document) | 2 |
| `<file>.yaml` (next to `.md`) | `--metadata-file` | PDF & EPUB (per document) | 2 |
| Inline YAML frontmatter in `<file>.md` | Document metadata | PDF & EPUB (per document) | 3 (highest) |

> **Format-specific metadata via defaults files:** All settings listed under
> *Metadata and Template Variables* below are placed at the top level of inline
> frontmatter, `<file>.yaml`, and `config/metadata.yaml`. If you need to set any
> of them for **PDF only** or **EPUB only**, nest them under the `metadata:` or
> `variables:` key inside `config/pdf.yaml`, `config/epub.yaml`,
> `<file>.pdf.yaml`, or `<file>.epub.yaml`.

### Metadata and Template Variables (Inline in `.md`, `<file>.yaml`, `config/metadata.yaml`)

#### Document Metadata (PDF & EPUB)

| Key | Target | Example / Default | Description |
|-----|--------|-------------------|-------------|
| `formats` | Both | `[epub, pdf]` *(default)* | Select which output formats to build: `[pdf]`, `[epub]`, `[epub, pdf]`, or a single string (`pdf`/`epub`). Works in frontmatter, sidecar/`book.yaml`, or `config/metadata.yaml`. |
| `md-links` | Both | `auto` *(default)* | Controls how local `.md`-to-`.md` links are rendered: `auto` (internal `#` anchors in books; relative `.pdf` links in PDF and plain text in EPUB for cross-doc references), `unwrap` (plain text in PDF too for cross-doc links), or `keep` (leave `.md` links untouched). |
| `title` | Both | `"Project Report"` | Main document title. |
| `subtitle` | Both | `"Annual Analysis"` | Subtitle shown on the title page and in metadata. |
| `author` | Both | `["Jane Doe"]` | Author(s) (single string or list). |
| `date` | Both | `"2026-12-30"` | Publication or document date. |
| `lang` | Both | `sv` *(default)* | BCP-47 language tag for hyphenation and localized labels. |
| `dir` | Both | `ltr` / `rtl` | Base text direction. |
| `abstract` | Both | `\|` *(multiline block)* | Summary displayed at the start of the document. |
| `abstract-title` | Both | `"Summary"` | Custom heading for the abstract block. |
| `keywords` | Both | `[sidoc, report]` | List of keywords embedded in PDF and EPUB metadata. |
| `subject` | Both | `"Technical Documentation"` | Subject field in PDF and EPUB metadata. |
| `description` | EPUB | `"Short description"` | Description in EPUB metadata (`dc:description`). |
| `rights` | EPUB | `"© 2026 Author"` | Copyright or license statement (`dc:rights`). |
| `publisher` | EPUB | `"Self-published"` | Publisher name (`dc:publisher`). |
| `identifier` | EPUB | `"urn:isbn:..."` | Unique publication identifier (e.g. ISBN/URN/UUID). |
| `creator` | EPUB | `[{role: editor, text: "..."}]` | Structured creator list with EPUB roles (`author`, `editor`, `translator`). |
| `thanks` | PDF | `"Thanks to..."` | Footnote attached to the document title. |
| `toc-title` | Both | `"Contents"` | Custom heading for the table of contents. |
| `header-includes` | Both | `["\\usepackage{...}"]` | Raw LaTeX (PDF) or HTML (EPUB) injected into the document header. |
| `include-before` | Both | `["..."]` | Raw content inserted immediately before the document body. |
| `include-after` | Both | `["..."]` | Raw content inserted immediately after the document body. |

#### PDF Layout, Document Class, and Page Geometry (XeLaTeX)

| Key | Target | Example / Default | Description |
|-----|--------|-------------------|-------------|
| `documentclass` | PDF | `report` *(default)* | LaTeX document class (`article`, `report`, `book`, `scrartcl`, `scrbook`, `memoir`). |
| `classoption` | PDF | `[twocolumn]` / `[onecolumn]` | Options passed to `\documentclass[...]` (e.g. `onecolumn`, `twocolumn`, `twoside`, `oneside`, `openany`, `draft`). |
| `papersize` | PDF | `a4` *(default)* | Page size (`a4`, `a5`, `letter`, `b5`, etc.). |
| `fontsize` | PDF | `10pt` *(default)* | Base body font size (`10pt`, `11pt`, `12pt`). |
| `linestretch` | PDF | `1.05` *(default)* | Line spacing multiplier via LaTeX `setspace`. |
| `geometry` | PDF | `["margin=2.5cm"]` *(default)* | Page margin/layout options for `geometry` (`top`, `bottom`, `left`, `right`, `inner`, `outer`, `landscape`). |
| `indent` | PDF | `true` / `false` | Enables paragraph indentation (note: `config/header.tex` sets `\parindent=0pt` by default). |
| `pagestyle` | PDF | `plain` / `headings` / `empty` | LaTeX page style (note: `config/header.tex` enables `fancy` by default). |
| `lof` | PDF | `true` / `false` | Include a List of Figures. |
| `lot` | PDF | `true` / `false` | Include a List of Tables. |
| `secnumdepth` | PDF | `3` | Heading depth numbered in PDF (`0` = chapters, `2` = subsections, etc.). |
| `subparagraph` | PDF | `true` / `false` | Preserves `\paragraph`/`\subparagraph` definitions (useful with `titlesec`). |

#### PDF Fonts (XeLaTeX / `fontspec` & `unicode-math`)

| Key | Target | Example / Default | Description |
|-----|--------|-------------------|-------------|
| `mainfont` | PDF | `"TeX Gyre Pagella"` *(default)* | Primary body serif font. |
| `sansfont` | PDF | `"Inter"` *(default)* | Sans-serif font. |
| `monofont` | PDF | `"Fira Code"` *(default)* | Monospace font for code blocks and inline code. |
| `mathfont` | PDF | `"TeX Gyre Pagella Math"` *(default)* | OpenType math font (`unicode-math`). |
| `CJKmainfont` | PDF | `"Noto Serif CJK SC"` | Font for Chinese, Japanese, or Korean text (`xeCJK`). |
| `mainfontoptions` | PDF | `["Numbers=OldStyle"]` | List of `fontspec` options for `mainfont`. |
| `sansfontoptions` | PDF | `["Scale=MatchLowercase"]` | List of `fontspec` options for `sansfont`. |
| `monofontoptions` | PDF | `["Scale=0.9"]` | List of `fontspec` options for `monofont`. |
| `mathfontoptions` | PDF | `["Scale=MatchLowercase"]` | List of `fontspec` options for `mathfont`. |
| `microtypeoptions` | PDF | `["protrusion=true"]` | Options passed to the LaTeX `microtype` package. |

#### PDF Links, Colors, and Bibliography

| Key | Target | Example / Default | Description |
|-----|--------|-------------------|-------------|
| `colorlinks` | PDF | `true` *(default)* | Use colored link text instead of colored boxes. |
| `linkcolor` | PDF | `"NavyBlue"` *(default)* | Color for internal cross-references and links. |
| `urlcolor` | PDF | `"NavyBlue"` *(default)* | Color for external URLs. |
| `toccolor` | PDF | `"NavyBlue"` *(default)* | Color for table-of-contents links. |
| `filecolor` | PDF | `"NavyBlue"` | Color for links to local files. |
| `citecolor` | PDF | `"NavyBlue"` | Color for bibliography citations. |
| `links-as-notes` | PDF | `true` / `false` | Print external URLs as footnotes (useful for print editions). |
| `bibliography` | Both | `"refs.bib"` | Path or list of paths to `.bib`/CSL-JSON bibliography files. |
| `csl` | Both | `"apa.csl"` | Path to a CSL citation style file. |
| `link-citations` | Both | `true` / `false` | Turn citations into clickable links to the bibliography. |
| `nocite` | Both | `'@*'` | Include references in the bibliography without citing them in the body. |
| `biblio-title` | PDF | `"References"` | Heading for the bibliography section in PDF. |

#### EPUB-Specific Metadata

| Key | Target | Example / Default | Description |
|-----|--------|-------------------|-------------|
| `cover-image` | EPUB | `"original/cover.png"` | Cover image (PNG/JPEG) for the EPUB book. |
| `cover-image-alt` | EPUB | `"Book cover"` | Alternative text (`alt`) for the cover image. |
| `belongs-to-collection` | EPUB | `"Technical Handbooks"` | Series or collection the publication belongs to (EPUB 3). |
| `group-position` | EPUB | `1` | Position/number within the collection (EPUB 3). |
| `ibooks` | EPUB | `{specified-fonts: true}` | Apple Books-specific OPF metadata fields. |

### Pandoc Defaults Settings (`config/pdf.yaml`, `config/epub.yaml`, `<file>.pdf.yaml`, `<file>.epub.yaml`)

These keys correspond to Pandoc CLI options and must be placed in defaults files
under `config/` (global) or as `<file>.pdf.yaml` / `<file>.epub.yaml` next to
the Markdown file (per document).

#### Shared Pandoc Defaults (PDF & EPUB)

| Key | Target | Example / Default | Description |
|-----|--------|-------------------|-------------|
| `standalone` | Both | `true` *(default)* | Produce a complete document with header/metadata and title block. |
| `toc` | Both | `true` *(default)* | Automatically generate a table of contents. |
| `toc-depth` | Both | `3` | Number of heading levels included in the TOC (`1`–`6`). |
| `number-sections` | Both | `true` *(default)* | Automatically number headings (`1`, `1.1`, `1.2`, etc.). |
| `number-offset` | Both | `[0]` or `[1, 0]` | Starting offset for section numbering. |
| `top-level-division` | Both | `chapter` / `section` / `part` | How `#` headings map to document divisions. |
| `shift-heading-level-by` | Both | `-1` or `1` | Shift all heading levels up or down by an integer. |
| `highlight-style` | Both | `pygments` / `kate` / `null` | Syntax highlighting theme for code blocks (`null` disables it). |
| `citeproc` | Both | `true` / `false` | Enable Pandoc's built-in CSL citation processor. |
| `bibliography` | Both | `["refs.bib"]` | List of bibliography files loaded by Pandoc. |
| `csl` | Both | `"apa.csl"` | CSL style file used by `citeproc`. |
| `filters` | Both | `["filter.lua"]` | Additional Pandoc or Lua filters beyond sidoc's built-in math filters. |
| `template` | Both | `"config/custom.tex"` | Path to a custom Pandoc template. |
| `include-in-header` | Both | `["config/header.tex"]` *(PDF)* | List of files injected into the document header/preamble. |
| `include-before-body` | Both | `["preface.tex"]` | List of files inserted immediately before the body. |
| `include-after-body` | Both | `["colophon.tex"]` | List of files inserted immediately after the body. |
| `variables` | Both | `{fontsize: 11pt}` | Template variables scoped strictly to this output format. |
| `metadata` | Both | `{toc-title: "Contents"}` | Metadata fields scoped strictly to this output format. |
| `resource-path` | Both | `[".", "images"]` | Extra search directories for images and external resources. |
| `strip-comments` | Both | `true` / `false` | Strip HTML comments from Markdown input. |
| `dpi` | Both | `96` | DPI used when computing image sizes without explicit dimensions. |

#### PDF-Specific Defaults (`config/pdf.yaml` and `<file>.pdf.yaml`)

| Key | Default in sidoc | Description |
|-----|------------------|-------------|
| `pdf-engine` | `xelatex` | LaTeX/PDF engine (`xelatex`, `lualatex`, `pdflatex`, `tectonic`, etc.). |
| `pdf-engine-opts` | *(unset)* | List of extra CLI flags passed to the PDF engine (e.g. `["-shell-escape"]`). |
| `listings` | `false` | Use the LaTeX `listings` package instead of Pandoc's `Highlighting` for code blocks. |
| `cite-method` | `citeproc` | Citation backend for LaTeX (`citeproc`, `natbib`, or `biblatex`). |

#### EPUB-Specific Defaults (`config/epub.yaml` and `<file>.epub.yaml`)

| Key | Default in sidoc | Description |
|-----|------------------|-------------|
| `to` | `epub3` | Output format (`epub3` or `epub2`). |
| `epub-chapter-level` | `2` | Heading level (`1`–`6`) at which Pandoc splits EPUB chapters into separate XHTML files. |
| `css` | `["config/epub.css"]` | List of CSS stylesheets embedded in the EPUB archive. |
| `epub-cover-image` | *(unset)* | Path to the EPUB cover image. |
| `epub-embed-font` | *(unset)* | List of font files (`.ttf`, `.otf`, `.woff`) to embed inside the EPUB package. |
| `epub-metadata` | *(unset)* | Path to a raw Dublin Core XML file for advanced EPUB metadata. |
| `epub-subdirectory` | `EPUB` | Content subdirectory name inside the EPUB archive. |
| `epub-title-page` | `true` | Controls whether an automatic title page is generated (`true`/`false`). |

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

### Recipe 4: One-Column or Two-Column Layout in PDF

To typeset a document in **two columns** in PDF (XeLaTeX), set `classoption`
with `twocolumn` – either inline in the `.md` frontmatter, in `<file>.yaml`, or
globally in `config/metadata.yaml`:

```yaml
classoption:
  - twocolumn
```

If you set `twocolumn` globally in `config/metadata.yaml` and want a specific
document to use **one column**, override it in that document's frontmatter or
`<file>.yaml`:

```yaml
classoption:
  - onecolumn
```

> **Tip:** You can combine multiple class options in the same list, such as
> `classoption: [twocolumn, twoside]` (or pair it with `landscape` in `geometry`
> for landscape two-column pages). This setting applies to PDF only; EPUB
> remains reflowable according to the reader's column settings.

### Recipe 5: Build Only PDF or Only EPUB (`formats`)

If a document or book only needs one output format, set `formats` in YAML
frontmatter, `<file>.yaml`, `book.yaml`, or globally in `config/metadata.yaml`:

```yaml
formats:
  - pdf
```

(Shorthand `formats: [pdf]` or `formats: epub` also works.) Both `sidoc-render`
and `sidocd` will skip the omitted format.

### Recipe 6: Adjusting EPUB Math Formula Size

Open `config/math.env` and change `MATH_CSS_SCALE` (for example, from `0.45` to
`0.40` for slightly smaller formulas, or `0.50` for larger ones). If `sidocd`
is running, it will automatically trigger a re-render.

---

# Multi-Chapter Books and Large Works (`book.yaml`)

When authoring a larger work – such as a book, technical handbook, or
multi-chapter report – it is often much cleaner to split the text across
multiple Markdown files (one file per chapter or organized into
subdirectories).

In `sidoc`, you do this by placing the files in a dedicated subdirectory under
`original/` and adding a manifest file named **`book.yaml`**.

## How Book Mode Works

- **Without `book.yaml`:** Each `.md` file in a folder is rendered 1-to-1 into
  its own `.epub` and `.pdf`.
- **With `book.yaml`:** The entire directory (including any nested
  subdirectories) is treated as **a single combined publication**. Individual
  chapter `.md` files are never rendered standalone; instead they are assembled
  in order into one shared EPUB and PDF (e.g. `original/my-book/book.yaml`
  $\rightarrow$ `rendered/my-book.epub` and `rendered/my-book.pdf`).
- **Cross-chapter references:** Heading IDs (`{#my-section}`), chapter
  numbering, and the table of contents span the entire book seamlessly so you
  can link freely across chapters (`[see Chapter 2](#struktur)`). Use
  chapter-scoped footnote labels (e.g. `[^ch1-1]`) or inline footnotes
  (`^[Text]`) to avoid label collisions.

## Directory Layout and Included Example Book

The repository includes a ready-to-inspect example book in
`original/example-book/`:

```text
original/
  example-book/
    book.yaml                # Manifest and shared book metadata
    book.epub.yaml           # Optional EPUB defaults (e.g. epub-chapter-level: 1)
    book.pdf.yaml            # Optional PDF defaults (e.g. top-level-division)
    01-inledning.md          # Chapter 1
    02-kapitelstruktur.md    # Chapter 2
    chapters/
      03-bilaga.md           # Chapter 3 inside a subdirectory
```

## Step-by-Step: Creating a New Book

1. Create a subdirectory inside `original/`, e.g. `original/my-book/`.
2. Add your chapter `.md` files (`01-intro.md`, `02-methods.md`, etc.,
   optionally inside nested folders such as `chapters/`). Start each chapter
   with a `#` heading.
3. Create `original/my-book/book.yaml` with the book's metadata and (optionally)
   explicit chapter order.
4. *(Optional)* Add `book.epub.yaml` (e.g. `epub-chapter-level: 1` so each `#`
   chapter becomes its own XHTML file in EPUB) and/or `book.pdf.yaml`.
5. Render manually or let `bin/sidocd` build automatically on save:

```bash
# All three invocations render the whole book to rendered/example-book.{epub,pdf}:
./bin/sidoc-render original/example-book/book.yaml
./bin/sidoc-render original/example-book
./bin/sidoc-render original/example-book/01-inledning.md
```

## Reference of YAML Settings in `book.yaml`

`book.yaml` serves both as the **book manifest** (read by `sidoc-render` and
`sidocd`) and as a **shared metadata file** (passed to Pandoc via
`--metadata-file`). Every metadata and template variable from *Complete
Reference of YAML Settings* works directly in `book.yaml`.

### Book-Specific Keys (`sidoc`)

| Key | Required | Default | Description |
|-----|----------|---------|-------------|
| `chapters` | No | All `*.md` recursively in sorted order | YAML list of relative paths (from the book directory) to chapter files in exact order, e.g. `01-intro.md` or `chapters/03-appendix.md`. |
| `output` | No | Book directory name | Custom output stem without extension. Example: `output: handbook-v2` in `original/my-book/book.yaml` writes `rendered/handbook-v2.epub` and `rendered/handbook-v2.pdf`. |

### Common Metadata and Layout Keys in `book.yaml`

| Key | Target | Example | Description |
|-----|--------|---------|-------------|
| `title` | Both | `"My Book"` | Main book title (shown on both PDF and EPUB title pages). |
| `subtitle` | Both | `"Parts I–III"` | Subtitle on the title page. |
| `author` | Both | `["Jane Doe"]` | Author(s) (string or list). |
| `date` | Both | `"2026-12-30"` | Publication or document date. |
| `lang` | Both | `en` / `sv` | BCP-47 language tag for hyphenation, labels, and metadata. |
| `rights` | EPUB | `"© 2026 Author"` | Copyright or license text. |
| `publisher` | EPUB | `"Self-published"` | Publisher name. |
| `identifier` | EPUB | `"urn:isbn:..."` | ISBN/URN/UUID for the book. |
| `keywords` | Both | `[handbook, sidoc]` | Metadata keywords. |
| `abstract` | Both | `\|` *(multiline block)* | Summary / blurb displayed on the title page. |
| `cover-image` | EPUB | `"cover.png"` | EPUB cover image (relative to the book directory). |
| `documentclass` | PDF | `report` / `book` | LaTeX document class. |
| `classoption` | PDF | `[twoside, openany]` | LaTeX class options (e.g. `twocolumn`, `twoside`). |
| `papersize` | PDF | `a4` / `a5` | PDF page size. |
| `fontsize` | PDF | `10pt` / `11pt` | Base PDF font size. |
| `geometry` | PDF | `["margin=2.5cm"]` | PDF page margins. |

### Optional Sidecar Files Inside the Book Directory

| File | Passed As | Typical Use |
|------|-----------|-------------|
| `book.pdf.yaml` | `--defaults` (PDF only) | `top-level-division: chapter`, `toc-depth: 2`, custom `include-in-header`. |
| `book.epub.yaml` | `--defaults` (EPUB only) | `epub-chapter-level: 1`, `epub-cover-image`, custom `css`. |

### Ready-to-Use `book.yaml` Template

```yaml
title: "Sidoc Example Book"
subtitle: "A multi-chapter book built with book.yaml"
author:
  - "Jane Doe"
date: "2026-12-30"
lang: en
rights: "© 2026 Jane Doe"
abstract: |
  Short summary displayed on both the PDF and EPUB title pages.

documentclass: report
papersize: a4
fontsize: 10pt

chapters:
  - 01-intro.md
  - 02-structure.md
  - chapters/03-appendix.md
```

## Real-Time Watching of Book Directories and Subdirectories

The background daemon `bin/sidocd` recursively watches `original/` and **all
nested subdirectories** using Linux `inotify` (and automatically adds watches
for newly created subdirectories while running):

- Saving any chapter file (even inside nested folders such as
  `original/example-book/chapters/03-bilaga.md`), or editing `book.yaml`,
  `book.pdf.yaml`, `book.epub.yaml`, a local CSS/TeX file, or an image inside
  the book directory walks up to the nearest `book.yaml` and schedules **one**
  debounced render job for the entire book.
- On startup (`scan_md_recursive`), the daemon compares the newest modification
  time across all files in the book directory against `rendered/<book>.epub`
  and `rendered/<book>.pdf`.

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
| `-v` | `--version` | | Print version information (from `VERSION`) and exit. |
| `-h` | `--help` | | Print usage information and exit. |

## Watching, Debouncing, and Job Queue Behavior

- **Initial scan:** On startup (unless `--no-initial` is passed), `sidocd`
  recursively scans `original/` and queues any standalone `.md` file or
  `book.yaml` book that is missing its `.epub` or `.pdf` output, or whose
  sources (including sidecar files, book assets, or global files in `config/`)
  have a newer modification time (`mtime`) than either output.
- **Dynamic subdirectories:** Creating new subdirectories inside `original/`
  while the daemon is running automatically registers new `inotify` watches,
  and removing a chapter file inside a book directory triggers an automatic
  book rebuild.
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

# Markdown Syntax and Inline LaTeX

`sidoc` runs Pandoc 3 with
`markdown+raw_html+tex_math_dollars+yaml_metadata_block`. This gives you full
Pandoc Markdown for document structure and formatting (working identically in
**both PDF and EPUB**), combined with inline TeX symbols via `$...$` and
PDF-specific LaTeX commands whenever you need fine-grained control over page
breaks or appendices.

## Markdown Syntax (PDF & EPUB)

### Headings, IDs, and Unnumbered Sections

Use `#` through `######` for heading levels 1–6. Pandoc attributes inside
`{...}` let you assign custom anchors for cross-references or exclude a single
heading from numbering:

```markdown
# Main Heading
## Subsection {#custom-id}
# Appendix {.unnumbered}

See also [the subsection](#custom-id).
```

### Inline Text Formatting (Emphasis, Bold, Italics, etc.)

| Markdown | Meaning | Result |
|----------|---------|--------|
| `*emphasized*` or `_emphasized_` | Emphasis (*italics*) | *emphasized* |
| `**strongly emphasized**` or `__strongly emphasized__` | Strong emphasis (**bold**) | **strongly emphasized** |
| `***bold italic***` | Combined bold and italic | ***bold italic*** |
| `~~strikethrough~~` | Strikeout text | ~~strikethrough~~ |
| `` `inline code` `` | Monospace inline code | `inline code` |
| `H~2~O` | Subscript | H~2~O |
| `2^10^` | Superscript | 2^10^ |

### Lists, Indentation, Blockquotes, and Horizontal Rules

Indentation (typically **2 or 4 spaces**) controls nesting and multi-paragraph
items in Pandoc Markdown:

```markdown
- First item
  - Nested sub-item (indented 2–4 spaces)
  - Another sub-item
- Second item

    An additional paragraph belonging to the second item (indented 4 spaces).

1. Ordered item 1
   1. Nested ordered item
   2. Second nested item
2. Ordered item 2

- [x] Completed task
- [ ] Remaining task
```

- **Blockquotes:** prefix lines with `> ` (nest with `>> `).
- **Horizontal rule:** `---` on its own line surrounded by blank lines.

### How the Colon (`:`) Works in Pandoc Markdown

The `:` character serves several distinct roles in Pandoc Markdown:

1. **Definition lists:** A term on one line followed by `: ` (colon + space)
   on the next line. Continuation paragraphs are indented by 4 spaces:

   ```markdown
   Sidoc
   : A local publishing system from Markdown to EPUB and PDF.

       Can include multiple paragraphs when indented by 4 spaces.

   Sidecar file
   : An optional `.yaml` file placed next to the `.md` file.
   ```

2. **Table column alignment:** Placing `:` in the separator row sets alignment
   (`:---` left, `:---:` centered, `---:` right).
3. **Table captions:** A line starting with `: ` directly below (or above) a
   table sets its caption.
4. **Fenced Divs (`:::`):** Three or more colons open and close a named block
   for custom CSS or filters (e.g. `::: {.note}` ... `:::`).
5. **YAML key–value pairs (`key: value`):** Used in YAML frontmatter, sidecar
   files, `book.yaml`, and `config/*.yaml`.

### Links, Images, and Footnotes

```markdown
# Link and image with width attribute
[Pandoc Manual](https://pandoc.org/MANUAL.html)
![System Overview](images/architecture.png){width=75%}

# Inline footnote and named footnote
Here is a short footnote^[Direct inline footnote.].
Here is a longer footnote[^detail].

[^detail]: The footnote body can live further down in the file and
    span multiple lines.
```

> **Image paths (`--resource-path`):** Relative image paths are automatically
> resolved against the document's directory (and in book mode, each chapter's
> directory plus the book root) and the project root. Keeping images in an
> `images/` folder next to your `.md` file or inside the book directory works
> cleanly for both PDF and EPUB.

#### Links Between Markdown Files (`.md`)

The Pandoc Lua filter `src/md_links.lua` resolves local `.md` links
automatically so the same Markdown source works seamlessly in editors/GitHub,
PDF, and EPUB:

| Link Type | PDF (`md-links: auto`) | EPUB (`md-links: auto`) |
|-----------|------------------------|-------------------------|
| **Intra-book (`book.yaml`)**, e.g. `[Appendix](chapters/03-bilaga.md)` or `[Details](../01-inledning.md#details)` | Clickable internal `#anchor` jump (uses `#fragment` if given, otherwise the target chapter's first heading ID or a fallback anchor) | Clickable internal `#anchor` jump |
| **Cross-document**, e.g. `[Manual](../manual-se.md)` or a chapter in another book (`../other-book/01.md`) | Relative link to the target's rendered `.pdf` (respecting `book.yaml` and custom `output:` names) | Unwrapped to plain text (preserves prose and keeps the EPUB container valid) |
| **Broken local `.md` link** (file missing) | Warning on `stderr` + unwrapped to plain text | Warning on `stderr` + unwrapped to plain text |
| **External URL** (`https://.../README.md`) | Untouched | Untouched |

Cross-document link behavior can be controlled via the `md-links` metadata key
in YAML frontmatter, sidecar files, `book.yaml`, or `config/metadata.yaml`:

- **`auto`** *(default)*: behavior shown in the table above.
- **`unwrap`**: keeps intra-book links as clickable `#anchor` jumps, but unwraps
  cross-document links to plain text in PDF as well (useful when distributing a
  standalone PDF without sibling files).
- **`keep`**: disables `.md` link rewriting.

### Fenced Code Blocks with Syntax Highlighting

Wrap code blocks in triple backticks with a language tag for syntax
highlighting. Add `.numberLines` for line numbers:

````markdown
```python {.numberLines startFrom="1"}
def greet(name: str) -> str:
    return f"Hello {name}!"
```
````

### Tables with Left, Center, and Right Alignment

Pipe tables control column alignment with colons (`:`) in the header separator
row and accept an optional caption line prefixed with `:`:

```markdown
| Left-aligned | Centered | Right-aligned |
|:-------------|:--------:|--------------:|
| Text A       |  Middle  |          12.5 |
| Text B       |  Short   |       1,024.0 |

: Example table with left, center, and right alignment.
```

Rendered output in both PDF and EPUB:

| Left-aligned | Centered | Right-aligned |
|:-------------|:--------:|--------------:|
| Text A       |  Middle  |          12.5 |
| Text B       |  Short   |       1,024.0 |

: Example table with left, center, and right alignment.

### Fenced Divs, Spans, and Raw HTML

- **Fenced Divs and Spans** (`::: {.class}` and `[text]{.class}`) let you tag
  blocks or inline text for custom EPUB styling via `config/epub.css` or a
  sidecar stylesheet.
- **Raw HTML** (such as `<kbd>Ctrl</kbd>+<kbd>C</kbd>` or `<br>`) works
  directly in EPUB because `raw_html` is enabled, and is ignored in PDF.

---

## Inline LaTeX and Document Commands (PDF Only)

You can write raw LaTeX commands directly inside Markdown. In **PDF**, they
are passed straight to XeLaTeX; in **EPUB**, Pandoc silently ignores them
without causing errors.

### Common LaTeX Commands in Document Flow

| Command | Effect in PDF (XeLaTeX) | Effect in EPUB |
|---------|-------------------------|----------------|
| `\newpage` | Forces a page break immediately. | Ignored |
| `\clearpage` | Starts a new page and flushes pending floats (figures/tables). | Ignored |
| `\appendix` | Switches subsequent `#` chapters to lettered appendices (`A`, `B`, `C`, …). | Ignored |
| `\tableofcontents` | Inserts a table of contents at the current position (when `toc: false`). | Ignored |
| `\listoffigures` | Inserts a List of Figures at the current position. | Ignored |
| `\listoftables` | Inserts a List of Tables at the current position. | Ignored |
| `\frontmatter` / `\mainmatter` / `\backmatter` | Switches page numbering and book structure (for `documentclass: book`). | Ignored |
| `\vspace{1cm}` / `\hspace{1em}` | Adds explicit vertical or horizontal spacing. | Ignored |
| `\noindent` | Suppresses first-line indentation on the following paragraph. | Ignored |
| `\thispagestyle{empty}` | Hides header and footer on the current page. | Ignored |

### Example: Appendices with `\appendix`

```markdown
\appendix

# Technical Specifications

This chapter becomes **Appendix A** in PDF.
```

> **Tip on format-specific raw blocks:** To target only PDF or only EPUB
> explicitly, use Pandoc raw attribute blocks: ```` ```{=latex} ... ``` ````
> (PDF only) and ```` ```{=html} ... ``` ```` (EPUB only).

---

## Common Inline Symbols and Arrows via `$...$` (PDF & EPUB)

Any TeX expression wrapped in `$...$` is typeset natively by XeLaTeX in PDF and
rendered to transparent high-DPI PNG images in EPUB – so all of these work in
**both formats**.

### Arrows

| Code | Result | Code | Result |
|------|--------|------|--------|
| `$\leftarrow$` | $\leftarrow$ | `$\Leftarrow$` | $\Leftarrow$ |
| `$\rightarrow$` | $\rightarrow$ | `$\Rightarrow$` | $\Rightarrow$ |
| `$\leftrightarrow$` | $\leftrightarrow$ | `$\Leftrightarrow$` | $\Leftrightarrow$ |
| `$\longleftarrow$` | $\longleftarrow$ | `$\longrightarrow$` | $\longrightarrow$ |
| `$\hookleftarrow$` | $\hookleftarrow$ | `$\mapsto$` | $\mapsto$ |
| `$\uparrow$` | $\uparrow$ | `$\downarrow$` | $\downarrow$ |

### Operators, Relations, and Common Symbols

| Code | Result | Code | Result |
|------|--------|------|--------|
| `$\pm$` | $\pm$ | `$\approx$` | $\approx$ |
| `$\times$` | $\times$ | `$\neq$` | $\neq$ |
| `$\cdot$` | $\cdot$ | `$\leq$` / `$\geq$` | $\leq$ / $\geq$ |
| `$\div$` | $\div$ | `$\equiv$` | $\equiv$ |
| `$\in$` / `$\notin$` | $\in$ / $\notin$ | `$\subset$` | $\subset$ |
| `$\cup$` / `$\cap$` | $\cup$ / $\cap$ | `$\forall$` / `$\exists$` | $\forall$ / $\exists$ |
| `$\infty$` | $\infty$ | `$\partial$` / `$\nabla$` | $\partial$ / $\nabla$ |
| `$90^\circ$` | $90^\circ$ | `$\alpha, \beta, \gamma, \Delta, \lambda, \pi, \Sigma, \Omega$` | $\alpha, \beta, \gamma, \Delta, \lambda, \pi, \Sigma, \Omega$ |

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

# Diagram Support (Graphviz, Mermaid, and PlantUML)

`sidoc` supports text-based diagrams directly inside Markdown via the Pandoc
Lua filter `src/diagram_to_img.lua` and helper script `src/render_diagram.py`.

## How Diagram Rendering Works

When you write a fenced code block tagged with a supported diagram language
(such as `dot` or `mermaid`), `sidoc` converts it automatically:

- **In PDF (XeLaTeX):** Rendered to **vector PDF** for crisp lines and text at
  any zoom level.
- **In EPUB 3:** Rendered to high-DPI **PNG** (default 300 DPI, configurable
  via `DIAGRAM_DPI` in `config/math.env`) and deduplicated inside the EPUB
  archive.
- **SHA-256 cache:** All rendered diagrams are cached in `.cache/diagrams/`
  (configurable via `SIDOC_DIAGRAM_CACHE`). Unchanged diagrams are never
  re-rendered.
- **Block attributes:** Attach optional `caption`, `width`, and `height`
  attributes directly on the fence, e.g.
  ```` ```{.dot caption="Architecture" width="80%"} ````.

## Graphviz (`dot`, `graphviz`, `neato`, `fdp`, `circo`, `twopi`)

**Graphviz** is a fast, native C tool with no browser dependency – ideal for
architecture diagrams, pipelines, dependency trees, and network graphs.

| Fence Class | Layout Engine | Best Suited For |
|-------------|---------------|-----------------|
| `dot` / `graphviz` | `dot` | Directed graphs, hierarchies, and flowcharts |
| `neato` | `neato` | Undirected network graphs (spring model) |
| `fdp` | `fdp` | Larger undirected graphs and clusters |
| `circo` | `circo` | Circular and cyclic layouts |
| `twopi` | `twopi` | Radial tree layouts |

### Graphviz Example

````markdown
```{.dot caption="Sidoc build pipeline" width="85%"}
digraph G {
  rankdir=LR;
  node [shape=box, style=rounded];
  Markdown -> Pandoc;
  Pandoc -> EPUB;
  Pandoc -> PDF;
}
```
````

Live rendered output in both PDF and EPUB:

```{.dot caption="Sidoc build pipeline" width="85%"}
digraph G {
  rankdir=LR;
  node [shape=box, style=rounded];
  Markdown -> Pandoc;
  Pandoc -> EPUB;
  Pandoc -> PDF;
}
```

## Mermaid (`mermaid`)

**Mermaid** is a popular text-based diagram language with concise syntax for
flowcharts (`flowchart`), sequence diagrams (`sequenceDiagram`), state
diagrams (`stateDiagram-v2`), class diagrams (`classDiagram`), and ER diagrams
(`erDiagram`).

### How Mermaid Works Locally

Because Mermaid relies on a browser's SVG/CSS engine for text measurement and
layout, rendering from the command line requires **`mmdc`**
(`@mermaid-js/mermaid-cli`), which runs headless Chromium in the background to
export transparent PNG or vector PDF:

```bash
# Install Mermaid CLI globally (requires Node.js / npm)
npm install -g @mermaid-js/mermaid-cli
```

As soon as `mmdc` is available in `PATH`, ```` ```mermaid ```` blocks work
automatically in `sidoc` – and thanks to `.cache/diagrams/`, `mmdc` only runs
when a diagram actually changes. If `mmdc` is not installed, `sidoc-render`
writes a clear diagnostic message to `rendered/<name>.err`.

### Mermaid Example

````markdown
```{.mermaid caption="Sequence flow in sidocd" width="80%"}
sequenceDiagram
  Editor->>sidocd: Saves file (.md / book.yaml)
  sidocd->>sidoc-render: Runs job after debounce
  sidoc-render->>rendered: Atomically writes EPUB and PDF
```
````

## PlantUML (`plantuml`)

If `plantuml` is installed in `PATH`, `sidoc` also supports ```` ```plantuml ````
blocks using the same pipeline (vector PDF for PDF, PNG for EPUB, cached in
`.cache/diagrams/`).

## Comparison: Graphviz vs. Mermaid

| Aspect | Graphviz (`dot`) | Mermaid (`mermaid`) |
|--------|------------------|---------------------|
| External tool | `dot` (Graphviz, native C binary) | `mmdc` (Node.js + headless Chromium) |
| Render speed | Milliseconds | ~1–2 seconds per new diagram (cached) |
| Strengths | Graphs, trees, architecture, exact layout | Sequence diagrams, flows, UML, states |
| Output in `sidoc` | Vector PDF (PDF) & 300 DPI PNG (EPUB) | Vector PDF (PDF) & high-DPI PNG (EPUB) |

---

# Testing and Troubleshooting

## Running the Test Suite

```bash
make test
```

The test suite in `tests/run_tests.sh` verifies five areas:

1. Unit tests for `src/mathml2tex.py`.
2. Direct rendering of `original/example.md` into both EPUB (checking embedded
   PNG math images, metadata, and absence of raw `<math>` tags) and PDF
   (`%PDF-` header).
3. Per-file sidecar configuration and language override (`lang: en`).
4. Multi-chapter book rendering (`original/example-book/book.yaml`) verifying
   TOC, section numbering, title page, nested subdirectory chapters, and PDF.
5. End-to-end test of the C11 daemon (`bin/sidocd -d`) covering live file
   creation, nested multi-chapter book watching, automatic rendering, and clean
   shutdown via `SIGTERM`.

## Error Logs in `rendered/` (`<name>.err`)

When a render fails (for example due to a LaTeX error, a missing chapter in
`book.yaml`, an invalid `formats` value, or a diagram error), `sidoc-render`
writes the full error output to a sibling **`.err`** file in the output
directory (e.g. `rendered/report.err` or `rendered/example-book.err`).

- Existing valid `.epub` and `.pdf` outputs in `rendered/` are never
  overwritten on failure.
- As soon as a subsequent render succeeds, the `.err` file is **removed
  automatically**.

## Common Troubleshooting Steps

- **Multi-chapter book is not combined:** Verify that the manifest is named
  exactly `book.yaml` (lowercase) inside a subdirectory of `original/`. If you
  specify `chapters:` in `book.yaml`, check that every relative path exists.
  Use chapter-unique footnote labels (e.g. `[^ch1-1]`) or inline footnotes
  (`^[Text]`) so footnote labels do not collide across chapters.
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
- **Missing or duplicate numbers (e.g. `1.`) in the EPUB table of contents:**
  Verify that `number-sections: true` is enabled in `config/epub.yaml` (or
  `<file>.epub.yaml`) and that `config/epub.css` is included (or that your
  custom CSS sets `nav#toc ol, ol.toc { list-style-type: none; }`).
- **Math PNG looks off or stale cache suspected:** Run `rm -rf .cache/math` (or
  `make clean && make`) and re-render the document.
