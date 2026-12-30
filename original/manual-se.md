---
title: "Sidoc – Användar- och konfigurationsmanual"
subtitle: "Automatiserad publicering från Markdown till EPUB och PDF med realtidsövervakning, TeX-matematik och MathML"
author:
  - "Sidoc-projektet"
date: "2026-12-30"
lang: sv
keywords:
  - sidoc
  - dokumentation
  - konfiguration
  - pandoc
  - xelatex
  - epub
  - pdf
  - mathml
abstract: |
  Denna manual dokumenterar arkitektur, installation, daglig användning,
  konfiguration, flerkapitelsböcker (book.yaml), Markdown-syntax, inline-LaTeX
  och matematikstöd i sidoc. Här beskrivs konfigurationshierarkin i tre nivåer,
  alla globala filer i config/, en fullständig YAML-referens, per-dokument-
  styrning via sidecar-filer och YAML-frontmatter, realtidsövervakning med
  bakgrundsdemonen sidocd samt testning och felsökning.
---

# Översikt

**sidoc** är ett lokalt, automatiserat dokumentations- och publiceringssystem
som omvandlar Markdown-källfiler i `original/` till färdiga **EPUB 3**- och
**PDF**-dokument i `rendered/`. Varje `.md`-fil i `original/` motsvaras 1-till-1
av en `.epub`-fil och en `.pdf`-fil i `rendered/`, med bevarad
underkatalogstruktur (till exempel blir `original/bok/kapitel1.md` till
`rendered/bok/kapitel1.epub` och `rendered/bok/kapitel1.pdf`).

Systemet bygger på följande huvudkomponenter:

- **`bin/sidocd` (C11-bakgrundsdemon):** Övervakar `original/` och `config/` i
  realtid med Linux `inotify`, samlar snabba sparningar med debounce, hanterar
  en parallell jobbkön och startar rendering i bakgrunden.
- **`bin/sidoc-render` (`src/render.sh`):** Orkestrerar Pandoc för att skapa
  både EPUB och PDF via en temporär arbetskatalog och atomisk flytt (`mv -f`),
  så att befintliga giltiga utdatafiler aldrig skadas vid ett misslyckat bygge.
- **Matematik-pipeline (`src/math_to_img.lua`, `src/mathml_to_tex.lua`,
  `src/render_math.py`, `src/mathml2tex.py`):** Hanterar både TeX-matematik
  (`$...$`, `$$...$$`) och rå Presentation MathML (`<math>...</math>`). I EPUB
  renderas formler till transparenta högupplösta PNG-bilder med
  baslinjejustering och SHA-256-cache i `.cache/math/`. I PDF konverteras
  MathML till riktiga Pandoc-matematiknoder så att `xelatex` sätter all
  matematik med vektortypografi.

## Katalogstruktur

| Katalog / Fil | Syfte |
|---------------|-------|
| `original/` | Markdown-källfiler (`.md`), valfria sidecar-konfigurationer (`.yaml`, `.pdf.yaml`, `.epub.yaml`) samt flerkapitelsböcker i underkataloger med `book.yaml` (t.ex. `original/example-book/`). |
| `rendered/` | Genererade `.epub`- och `.pdf`-filer med samma relativa sökväg som i `original/`. |
| `config/` | Globala konfigurationsfiler (`metadata.yaml`, `pdf.yaml`, `header.tex`, `epub.yaml`, `epub.css`, `math.env`). |
| `src/` | Källkod för C11-demonen, render-skript, Pandoc Lua-filter och Python-verktyg för matematik. |
| `bin/` | Kompilerad demon (`sidocd`) och körbart render-verktyg (`sidoc-render`). |
| `tests/` | Automatiserad testsvit (`tests/run_tests.sh`, körs med `make test`). |
| `.cache/math/` | Innehållsadresserad SHA-256-cache för renderade PNG-formler till EPUB. |

---

# Installation, bygge och snabbstart

## Systemkrav

`sidoc` använder standardverktyg i Linux utan externa nätverksberoenden:

- **C11-kompilator och byggverktyg:** `gcc` och `make`
- **Dokumentkonvertering:** `pandoc` (testat med Pandoc 3.x)
- **TeX Live:** `xelatex`, `latex`, `dvipng` samt paketen `amsmath`, `amssymb`,
  `amsfonts`, `preview`, `microtype`, `booktabs`, `fancyhdr` och `mathpazo`
- **Typsnitt (för standardkonfigurationen):** `TeX Gyre Pagella`,
  `TeX Gyre Pagella Math`, `Inter` och `Fira Code`
- **Python 3:** med paketen `lxml` och `Pillow` (`PIL`)

## Bygg och test

```bash
# Kompilerar bin/sidocd (C11) och installerar bin/sidoc-render
make

# Kör hela testsviten (enhetstester, direktrendering, sidecar och demontest)
make test

# Rensar kompilerade binärer, objektfiler och .cache/
make clean
```

## Snabbstart

```bash
# Rendera en enskild fil manuellt
./bin/sidoc-render original/example.md

# Rendera en flerkapitelsbok manuellt (via book.yaml eller bokmappen)
./bin/sidoc-render original/example-book/book.yaml

# Visa installerad version
./bin/sidocd --version
./bin/sidoc-render --version

# Rendera med egna kataloger (alla argument utom det första är valfria)
./bin/sidoc-render original/example.md ./original ./rendered ./config

# Starta bakgrundsdemonen i förgrunden (bra vid utveckling)
./bin/sidocd

# Starta som riktig Unix-bakgrundsdemon med PID-fil och loggfil
./bin/sidocd -d -p /tmp/sidocd.pid -l /tmp/sidocd.log

# Stoppa demonen snyggt (väntar in pågående jobb och tar bort PID-filen)
kill "$(cat /tmp/sidocd.pid)"
```

---

# Konfiguration och styrning

Konfigurationsmodellen i `sidoc` är byggd för att vara både **förutsägbar** och
**finkornig**. Du kan sätta en enhetlig husstil för alla dokument i `config/`,
samtidigt som enskilda dokument kan avvika i språk, typsnitt, marginaler,
innehållsförteckning eller CSS utan att påverka andra filer.

## Konfigurationshierarkin i tre nivåer

Inställningar laddas i **tre nivåer** där en mer specifik nivå alltid skriver
över en mer generell:

1. **Nivå 1 – Global standard (`config/`):** Gäller alla dokument i hela
   projektet.
2. **Nivå 2 – Sidecar-filer per dokument (`original/`):** Läggs i samma katalog
   som `<fil>.md` med samma filstam:
   - `<fil>.yaml` – gemensam metadata för både PDF och EPUB
   - `<fil>.pdf.yaml` – Pandoc-defaults enbart för PDF
   - `<fil>.epub.yaml` – Pandoc-defaults enbart för EPUB
3. **Nivå 3 – YAML-frontmatter i `<fil>.md`:** Ligger överst i själva
   Markdown-filen mellan `---`-markörer och har högst prioritet för
   dokumentmetadata och mallvariabler.

### Viktig skillnad: Pandoc-defaults kontra metadata

För att styra `sidoc` effektivt är det viktigt att känna till hur Pandoc skiljer
mellan **defaults-filer** (`--defaults`) och **metadata** (`--metadata-file`
samt YAML-frontmatter):

- **Defaults-filer** (`config/pdf.yaml`, `config/epub.yaml`, `<fil>.pdf.yaml`,
  `<fil>.epub.yaml`) styr **Pandocs egna kommandoradsalternativ**, såsom
  `pdf-engine`, `to`, `standalone`, `toc`, `number-sections`,
  `epub-chapter-level`, `include-in-header` och `css`.
- **Metadatafiler och frontmatter** (`config/metadata.yaml`, `<fil>.yaml` och
  YAML-frontmatter i `<fil>.md`) styr **dokumentvariabler och mallparametrar**,
  såsom `title`, `subtitle`, `author`, `date`, `lang`, `abstract`, `mainfont`,
  `sansfont`, `monofont`, `mathfont`, `fontsize`, `linestretch`, `papersize`,
  `geometry`, `documentclass` och länkfärger.

Det är just därför de globala typografi- och språkinställningarna ligger i
`config/metadata.yaml` och **inte** direkt i `config/pdf.yaml` eller
`config/epub.yaml`. På så sätt kan både `<fil>.yaml` och YAML-frontmatter
enkelt skriva över enskilda variabler (till exempel `lang: en` eller
`fontsize: 11pt`) utan att resten av standardinställningarna går förlorade.

### Exakt laddningsordning i `sidoc-render`

När `bin/sidoc-render` kör Pandoc skickas konfigurationsfilerna i följande
ordning (senare fil vinner över tidigare vid krock):

**För EPUB:**

1. `--defaults=config/epub.yaml` (om filen finns)
2. `--defaults=<fil>.epub.yaml` (om sidecar-filen finns)
3. `--metadata-file=config/metadata.yaml` (om filen finns)
4. `--metadata-file=<fil>.yaml` (om sidecar-filen finns)
5. YAML-frontmatter inne i `<fil>.md`

**För PDF:**

1. `--defaults=config/pdf.yaml` (om filen finns)
2. `--defaults=<fil>.pdf.yaml` (om sidecar-filen finns)
3. `--metadata-file=config/metadata.yaml` (om filen finns)
4. `--metadata-file=<fil>.yaml` (om sidecar-filen finns)
5. YAML-frontmatter inne i `<fil>.md`

> **Observera om `toc` och `number-sections`:** Eftersom `toc: true` och
> `number-sections: true` sätts som Pandoc-defaults i `config/pdf.yaml` och
> `config/epub.yaml` räcker det normalt inte att skriva `toc: false` enbart i
> YAML-frontmatter för att stänga av dem. För att stänga av innehållsförteckning
> eller sektionsnumrering för en enskild fil använder du sidecar-filerna
> `<fil>.pdf.yaml` och/eller `<fil>.epub.yaml` (se recepten längre ner).

---

## Globala konfigurationsfiler i `config/`

Alla ändringar i katalogen `config/` upptäcks automatiskt av `sidocd` och
triggar omrendering av **samtliga** `.md`-filer i `original/`.

### `config/metadata.yaml` – Global metadata och typografi

Denna fil sätter standardvärden som delas av PDF och EPUB. Standardinnehållet
ger en klassisk Palatino-typografi på A4 med svenska som standardspråk:

| Nyckel | Standardvärde | Beskrivning |
|--------|---------------|-------------|
| `lang` | `sv` | BCP-47-språkkod. Styr avstavning och lokaliserade rubriker i XeLaTeX samt `dc:language`/`xml:lang` i EPUB. |
| `documentclass` | `report` | LaTeX-dokumentklass för PDF (`report`, `article`, `book`, `scrartcl` m.fl.). |
| `papersize` | `a4` | Pappersformat i PDF (t.ex. `a4`, `letter`, `a5`). |
| `fontsize` | `10pt` | Basstorlek för brödtext i PDF (`10pt`, `11pt`, `12pt`). |
| `linestretch` | `1.05` | Radavståndsfaktor i PDF (via LaTeX-paketet `setspace`). |
| `geometry` | `["margin=2.5cm"]` | Lista av argument till LaTeX-paketet `geometry` (t.ex. `top=2.5cm`, `bottom=2.5cm`, `left=3cm`, `right=2cm`). |
| `mainfont` | `"TeX Gyre Pagella"` | Brödtexttypsnitt i XeLaTeX (Palatino-familjen). |
| `sansfont` | `"Inter"` | Sans-serif-typsnitt i XeLaTeX. |
| `monofont` | `"Fira Code"` | Monospace-typsnitt för kodblock och inline-kod i XeLaTeX. |
| `mathfont` | `"TeX Gyre Pagella Math"` | OpenType-matematiktypsnitt i XeLaTeX (`unicode-math`). |
| `colorlinks` | `true` | Färgade länkar i stället för färgade rutor kring länkar i PDF. |
| `linkcolor` | `"NavyBlue"` | Färg för interna länkar i PDF. |
| `urlcolor` | `"NavyBlue"` | Färg för externa webbadresser i PDF. |
| `toccolor` | `"NavyBlue"` | Färg för länkar i innehållsförteckningen i PDF. |

### `config/pdf.yaml` – Globala Pandoc-inställningar för PDF

Styr hur Pandoc anropar XeLaTeX:

```yaml
pdf-engine: xelatex
standalone: true
toc: true
number-sections: true
include-in-header:
  - config/header.tex
```

| Nyckel | Standardvärde | Beskrivning |
|--------|---------------|-------------|
| `pdf-engine` | `xelatex` | LaTeX-motor med fullt stöd för UTF-8 och OpenType-typsnitt. |
| `standalone` | `true` | Genererar ett fullständigt LaTeX-dokument med preamble och titelsida. |
| `toc` | `true` | Infogar automatiskt innehållsförteckning i början av dokumentet. |
| `number-sections` | `true` | Numrerar rubriker automatiskt (`1`, `1.1`, `1.2` osv.). |
| `include-in-header` | `["config/header.tex"]` | Lista med LaTeX-filer som infogas i dokumentets preamble. Sökvägar upplöses relativt projektroten. |

Du kan även lägga till fler Pandoc-defaults här, till exempel `toc-depth: 3`
eller `top-level-division: chapter` (lämpligt om du använder
`documentclass: report` eller `book`).

### `config/header.tex` – Anpassningsbar LaTeX-preamble

Filen inkluderas i alla PDF-byggen via `include-in-header` i `config/pdf.yaml`.
I standardutförandet laddar den:

- `\usepackage{microtype}` – optisk marginaljustering och förbättrad typografi.
- `\usepackage{booktabs}` – snyggare tabellinjer.
- `\usepackage{fancyhdr}` – diskret sidhuvud med aktuell sektion (`\leftmark`)
  till vänster och centrerat sidnummer (`\thepage`) i sidfoten.
- `\setlength{\parskip}{0.4em}` och `\setlength{\parindent}{0pt}` – modernt
  styckemellanrum utan indrag.

Här kan du lägga in egna LaTeX-makron (`\newcommand`), anpassa sidhuvuden,
ladda extra paket eller justera marginal- och rubrikstilar.

### `config/epub.yaml` – Globala Pandoc-inställningar för EPUB

Styr EPUB 3-genereringen:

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

| Nyckel | Standardvärde | Beskrivning |
|--------|---------------|-------------|
| `to` | `epub3` | Utdataformatet EPUB 3. |
| `standalone` | `true` | Skapar ett komplett EPUB-paket med metadata och navigering. |
| `toc` | `true` | Skapar innehållsförteckning i EPUB-läsaren. |
| `number-sections` | `true` | Numrerar kapitel och rubriker automatiskt (`1`, `1.1`, `1.2` osv.) i både text och innehållsförteckning. |
| `epub-title-page` | `true` | Genererar en dedikerad rubrik- och titelsida (`title_page.xhtml`) utifrån dokumentets YAML-metadata (`title`, `subtitle`, `author`, `publisher`, `date`, `rights`, `abstract`). |
| `epub-chapter-level` | `2` | Rubriknivå där nya XHTML-filer (kapitelbrytningar) skapas (`1` = bara `#`, `2` = `#` och `##`). |
| `css` | `["config/epub.css"]` | CSS-stilmallar som bäddas in i EPUB-filen. |

### `config/epub.css` – Typografi och matematikstil i EPUB

Stilmall som styr utseendet i EPUB-läsare:

- **`body`**: Palatino-kompatibel typsnittsstack (`"TeX Gyre Pagella"`,
  `"Palatino Linotype"`, `Palatino`, `Georgia`, `serif`), radavstånd `1.45`.
- **`h1`–`h6`**: Sans-serif (`"Inter"`, systemfonter) med `page-break-after: avoid`.
- **`code`, `pre`**: Monospace (`"Fira Code"`, `"DejaVu Sans Mono"`), lätt
  ram och bakgrundsfärg för kodblock.
- **`table`, `th`, `td`, `blockquote`**: Diskreta ramar och avstånd.
- **Rubrik- och titelsida (`section.titlepage`):** Centrerad bok-/rapportstil
  motsvarande LaTeX-titelsidan, med typografi och avstånd för `h1.title`,
  `p.subtitle`, `p.author`, `p.publisher`, `p.date`, `div.rights` samt en
  avgränsad `div.abstract`-ruta med centrerad `div.abstract-title`.
- **Innehållsförteckning (`nav#toc ol`, `ol.toc`):** Sätter
  `list-style-type: none` samt tydligt indrag och avstånd för
  `span.header-section-number` / `span.toc-section-number`. Detta är viktigt
  eftersom en egen CSS-fil ersätter Pandocs standard-CSS – utan
  `list-style-type: none` visar många EPUB-läsare egna HTML-listnummer (ofta
  `1.` på flera rader) utöver Pandocs kapitelnumrering.
- **Matematikklasser:**
  - `img.math-inline` – inline-formler på samma rad som löpande text.
  - `p.math-display-wrapper`, `div.math-display-wrapper` – centrerad behållare
    för display-ekvationer med `page-break-inside: avoid`.
  - `img.math-display` – själva bilden för display-formler.

### `config/math.env` – Inställningar för matematik-PNG i EPUB

`sidoc-render` läser in `config/math.env` (med `source`) innan Pandoc körs.
Variablerna styr både `src/render_math.py` och `src/math_to_img.lua`:

| Variabel | Standardvärde | Beskrivning |
|----------|---------------|-------------|
| `MATH_DPI` | `300` | Upplösning i DPI för `dvipng`. Högre värde ger skarpare formler på högupplösta skärmar men något större PNG-filer. |
| `MATH_FONT_SIZE` | `10pt` | TeX-dokumentets basstorlek (`10pt`, `11pt`, `12pt`) – bör matcha PDF:ens `fontsize`. |
| `MATH_TEX_FONT` | `mathpazo` | LaTeX-paket för matematiktypsnitt. `mathpazo` matchar Palatino (`TeX Gyre Pagella`). Lämna tomt för standard Computer Modern. |
| `MATH_CSS_SCALE` | `0.45` | Skalfaktor från PNG-pixlar till CSS-pixlar (`width`, `height` och `vertical-align` i `math_to_img.lua`). Justera om formlerna upplevs för stora eller små relativt brödtexten i din EPUB-läsare. |
| `SIDOC_MATH_CACHE` | `.cache/math` | Kan sättas som miljövariabel i skalet eller i `config/math.env` för att flytta bildcachen till en annan katalog. |

> **Cachning:** Cache-nyckeln i `render_math.py` är en SHA-256-hash över
> `(display, dpi, font_size, tex_font, tex)`. Om du ändrar `MATH_DPI`,
> `MATH_FONT_SIZE` eller `MATH_TEX_FONT` genereras nya PNG-filer automatiskt
> utan att du behöver rensa `.cache/math/`. Ändringar av `MATH_CSS_SCALE`
> påverkar enbart den genererade HTML/CSS-skalningen i EPUB och slår igenom
> direkt vid nästa rendering.

---

## Per-dokument-styrning med sidecar-filer

I katalogen `original/` kan du placera valfria YAML-filer bredvid ett dokument
för att styra just det dokumentet utan att ändra globala filer i `config/`.
Anta att dokumentet heter `original/rapporter/q4.md`:

| Sidecar-fil | Laddas som | Användningsområde |
|-------------|------------|-------------------|
| `original/rapporter/q4.yaml` | `--metadata-file` (EPUB & PDF) | Gemensam metadata som `author`, `lang`, `rights`, `mainfont`, `geometry`, `fontsize`. |
| `original/rapporter/q4.pdf.yaml` | `--defaults` (enbart PDF) | PDF-specifika Pandoc-alternativ som `toc: false`, `number-sections: false`, `toc-depth: 2` eller egen `include-in-header`. |
| `original/rapporter/q4.epub.yaml` | `--defaults` (enbart EPUB) | EPUB-specifika Pandoc-alternativ som `toc: false`, `epub-chapter-level: 1`, `epub-cover-image` eller egen `css`. |

När `sidocd` körs bevakar demonen automatiskt dessa tre sidecar-ändelser. Om du
sparar `q4.yaml`, `q4.pdf.yaml` eller `q4.epub.yaml` triggas en automatisk
omrendering av `q4.md` (förutsatt att `q4.md` finns).

### Exempel på sidecar-filer

**`original/rapporter/q4.yaml`** (gemensam metadata):

```yaml
author:
  - "Anna Andersson"
  - "Erik Eriksson"
lang: en
fontsize: 11pt
linestretch: 1.15
geometry:
  - margin=2cm
```

**`original/rapporter/q4.pdf.yaml`** (enbart PDF):

```yaml
toc: false
number-sections: false
include-in-header:
  - config/header.tex
  - original/rapporter/extra-macros.tex
```

**`original/rapporter/q4.epub.yaml`** (enbart EPUB):

```yaml
epub-chapter-level: 1
css:
  - config/epub.css
  - original/rapporter/custom.css
```

> **Tips om listor i Pandoc-defaults:** När en senare `--defaults`-fil anger en
> lista såsom `include-in-header` eller `css` ersätter den listan från den
> globala defaults-filen. Ta därför med `config/header.tex` respektive
> `config/epub.css` i listan om du vill *lägga till* ovanpå standardstilen i
> stället för att ersätta den helt.

---

## YAML-frontmatter i Markdown-filen

För metadata som hör direkt till texten är YAML-frontmatter högst upp i
`.md`-filen oftast smidigast:

```yaml
---
title: "Projektrapport"
subtitle: "Analys och resultat"
author:
  - "Förnamn Efternamn"
date: "2026-12-30"
lang: sv
rights: "© 2026 Förnamn Efternamn"
keywords:
  - rapport
  - analys
abstract: |
  Kort sammanfattning som visas i både PDF och EPUB.

# Valfria typografi- och layoutöverskrivningar för enbart denna fil:
mainfont: "TeX Gyre Pagella"
fontsize: 11pt
linestretch: 1.15
geometry:
  - margin=2cm
---
```

---

## Språk- och lokaliseringsstyrning

Språket styrs via nyckeln `lang` med en standardiserad BCP-47-språkkod. Den kan
sättas globalt i `config/metadata.yaml` (standard: `sv`), per fil i
`<fil>.yaml` eller direkt i YAML-frontmatter.

| Språk | Kod | Effekt i PDF (XeLaTeX) | Effekt i EPUB 3 |
|-------|-----|------------------------|-----------------|
| Svenska | `sv` | Svensk avstavning, *Innehåll*, *Figur* | `<dc:language>sv</dc:language>`, `xml:lang="sv"` |
| Engelska (US) | `en` | Engelsk avstavning, *Contents*, *Figure* | `<dc:language>en</dc:language>`, `xml:lang="en"` |
| Engelska (UK) | `en-GB` | Brittisk avstavning och rubriker | `<dc:language>en-GB</dc:language>`, `xml:lang="en-GB"` |
| Tyska | `de` | Tysk avstavning, *Inhaltsverzeichnis* | `<dc:language>de</dc:language>`, `xml:lang="de"` |
| Franska | `fr` | Fransk avstavning och typografiska mellanslag | `<dc:language>fr</dc:language>`, `xml:lang="fr"` |

---

## Sammanställning av alla YAML-inställningar

Nedan följer en komplett referens över de YAML-inställningar som stöds i `sidoc`
(via Pandoc 3, XeLaTeX och EPUB 3), uppdelad efter **var** inställningarna kan
placeras.

### Var kan olika YAML-inställningar skrivas?

| Plats | Typ i Pandoc | Påverkar | Prioritet |
|-------|--------------|----------|-----------|
| `config/pdf.yaml` | `--defaults` | PDF (globalt) | 1 (lägst) |
| `config/epub.yaml` | `--defaults` | EPUB (globalt) | 1 (lägst) |
| `config/metadata.yaml` | `--metadata-file` | PDF & EPUB (globalt) | 1 (lägst) |
| `<fil>.pdf.yaml` (bredvid `.md`) | `--defaults` | PDF (per dokument) | 2 |
| `<fil>.epub.yaml` (bredvid `.md`) | `--defaults` | EPUB (per dokument) | 2 |
| `<fil>.yaml` (bredvid `.md`) | `--metadata-file` | PDF & EPUB (per dokument) | 2 |
| YAML-frontmatter inline i `<fil>.md` | Metadata i dokumentet | PDF & EPUB (per dokument) | 3 (högst) |

> **Format-specifik metadata via defaults-filer:** Alla inställningar i tabellerna
> under *Metadata- och mallinställningar* nedan skrivs direkt på toppnivå i
> frontmatter, `<fil>.yaml` och `config/metadata.yaml`. Om du vill sätta någon av
> dem **enbart** för PDF eller **enbart** för EPUB kan du i stället lägga den
> under nyckeln `metadata:` eller `variables:` i `config/pdf.yaml`,
> `config/epub.yaml`, `<fil>.pdf.yaml` eller `<fil>.epub.yaml`.

### Metadata- och mallinställningar (inline i `.md`, `<fil>.yaml`, `config/metadata.yaml`)

#### Dokumentmetadata (PDF & EPUB)

| Nyckel | Format | Exempel / Standard | Beskrivning |
|--------|--------|--------------------|-------------|
| `formats` | Båda | `[epub, pdf]` *(standard)* | Styr vilka format som byggs: `[pdf]`, `[epub]`, `[epub, pdf]` eller enskild sträng (`pdf`/`epub`). Kan sättas i frontmatter, sidecar/`book.yaml` eller globalt i `config/metadata.yaml`. |
| `md-links` | Båda | `auto` *(standard)* | Styr hur lokala länkar till andra `.md`-filer hanteras: `auto` (interna `#`-ankare i böcker, relativa `.pdf`-länkar i PDF och ren text i EPUB för korsdokument), `unwrap` (ren text även i PDF för korsdokument) eller `keep` (rör inte `.md`-länkar). |
| `title` | Båda | `"Projektrapport"` | Dokumentets huvudtitel. |
| `subtitle` | Båda | `"Årsanalys"` | Undertitel på titelsidan och i metadata. |
| `author` | Båda | `["Anna Andersson"]` | Författare (enskild sträng eller lista). |
| `date` | Båda | `"2026-12-30"` | Publicerings- eller dokumentdatum. |
| `lang` | Båda | `sv` *(standard)* | BCP-47-språkkod för avstavning och lokaliserade rubriker. |
| `dir` | Båda | `ltr` / `rtl` | Textriktning i dokumentet. |
| `abstract` | Båda | `\|` *(flerradsblock)* | Sammanfattning som visas i början av dokumentet. |
| `abstract-title` | Båda | `"Sammanfattning"` | Egen rubrik för sammanfattningen. |
| `keywords` | Båda | `[sidoc, rapport]` | Lista av nyckelord för PDF- och EPUB-metadata. |
| `subject` | Båda | `"Teknisk dokumentation"` | Ämnesfält i PDF- och EPUB-metadata. |
| `description` | EPUB | `"Kort beskrivning"` | Beskrivning i EPUB-metadata (`dc:description`). |
| `rights` | EPUB | `"© 2026 Författaren"` | Upphovsrätts- eller licensuppgift (`dc:rights`). |
| `publisher` | EPUB | `"Eget förlag"` | Utgivare (`dc:publisher`). |
| `identifier` | EPUB | `"urn:isbn:..."` | Unik publikationsidentifierare (t.ex. ISBN/URN/UUID). |
| `creator` | EPUB | `[{role: editor, text: "..."}]` | Detaljerad skaparlista med EPUB-roller (`author`, `editor`, `translator`). |
| `thanks` | PDF | `"Tack till..."` | Fotnot kopplad till dokumenttiteln. |
| `toc-title` | Båda | `"Innehåll"` | Egen rubrik för innehållsförteckningen. |
| `header-includes` | Båda | `["\\usepackage{...}"]` | Rå LaTeX-kod (PDF) eller HTML (EPUB) som infogas i huvudet. |
| `include-before` | Båda | `["..."]` | Rå kod/text som infogas direkt före brödtexten. |
| `include-after` | Båda | `["..."]` | Rå kod/text som infogas direkt efter brödtexten. |

#### PDF-layout, dokumentklass och sidformat (XeLaTeX)

| Nyckel | Format | Exempel / Standard | Beskrivning |
|--------|--------|--------------------|-------------|
| `documentclass` | PDF | `report` *(standard)* | LaTeX-dokumentklass (`article`, `report`, `book`, `scrartcl`, `scrbook`, `memoir`). |
| `classoption` | PDF | `[twocolumn]` / `[onecolumn]` | Alternativ till `\documentclass[...]` (t.ex. `onecolumn`, `twocolumn`, `twoside`, `oneside`, `openany`, `draft`). |
| `papersize` | PDF | `a4` *(standard)* | Pappersstorlek (`a4`, `a5`, `letter`, `b5` m.fl.). |
| `fontsize` | PDF | `10pt` *(standard)* | Basstorlek för brödtext (`10pt`, `11pt`, `12pt`). |
| `linestretch` | PDF | `1.05` *(standard)* | Radavståndsfaktor via LaTeX-paketet `setspace`. |
| `geometry` | PDF | `["margin=2.5cm"]` *(standard)* | Marginaler och sidmått till `geometry` (`top`, `bottom`, `left`, `right`, `inner`, `outer`, `landscape`). |
| `indent` | PDF | `true` / `false` | Aktiverar styckeindrag (obs: `config/header.tex` sätter `\parindent=0pt` som standard). |
| `pagestyle` | PDF | `plain` / `headings` / `empty` | LaTeX-sidstil (obs: `config/header.tex` sätter `fancy` som standard). |
| `lof` | PDF | `true` / `false` | Inkluderar figurförteckning (*List of Figures*). |
| `lot` | PDF | `true` / `false` | Inkluderar tabellförteckning (*List of Tables*). |
| `secnumdepth` | PDF | `3` | Djup för sektionsnumrering i PDF (`0` = kapitel, `2` = underrubriker osv.). |
| `subparagraph` | PDF | `true` / `false` | Bevarar `\paragraph`/`\subparagraph` (används ihop med `titlesec`). |

#### PDF-typsnitt (XeLaTeX / `fontspec` & `unicode-math`)

| Nyckel | Format | Exempel / Standard | Beskrivning |
|--------|--------|--------------------|-------------|
| `mainfont` | PDF | `"TeX Gyre Pagella"` *(standard)* | Brödtexttypsnitt (serif). |
| `sansfont` | PDF | `"Inter"` *(standard)* | Sans-serif-typsnitt. |
| `monofont` | PDF | `"Fira Code"` *(standard)* | Monospace-typsnitt för kodblock och inline-kod. |
| `mathfont` | PDF | `"TeX Gyre Pagella Math"` *(standard)* | OpenType-matematiktypsnitt (`unicode-math`). |
| `CJKmainfont` | PDF | `"Noto Serif CJK SC"` | Typsnitt för kinesisk, japansk eller koreansk text (`xeCJK`). |
| `mainfontoptions` | PDF | `["Numbers=OldStyle"]` | Lista av `fontspec`-alternativ för `mainfont`. |
| `sansfontoptions` | PDF | `["Scale=MatchLowercase"]` | Lista av `fontspec`-alternativ för `sansfont`. |
| `monofontoptions` | PDF | `["Scale=0.9"]` | Lista av `fontspec`-alternativ för `monofont`. |
| `mathfontoptions` | PDF | `["Scale=MatchLowercase"]` | Lista av `fontspec`-alternativ för `mathfont`. |
| `microtypeoptions` | PDF | `["protrusion=true"]` | Alternativ som skickas till LaTeX-paketet `microtype`. |

#### PDF-länkar, färger och bibliografi

| Nyckel | Format | Exempel / Standard | Beskrivning |
|--------|--------|--------------------|-------------|
| `colorlinks` | PDF | `true` *(standard)* | Färgad länktext i stället för färgade ramar kring länkar. |
| `linkcolor` | PDF | `"NavyBlue"` *(standard)* | Färg på interna korsreferenser och länkar. |
| `urlcolor` | PDF | `"NavyBlue"` *(standard)* | Färg på externa webbadresser. |
| `toccolor` | PDF | `"NavyBlue"` *(standard)* | Färg på länkar i innehållsförteckningen. |
| `filecolor` | PDF | `"NavyBlue"` | Färg på länkar till lokala filer. |
| `citecolor` | PDF | `"NavyBlue"` | Färg på litteraturhänvisningar. |
| `links-as-notes` | PDF | `true` / `false` | Skriver ut externa URL:er som fotnoter (praktiskt för tryck). |
| `bibliography` | Båda | `"refs.bib"` | Sökväg eller lista av sökvägar till `.bib`/CSL-JSON-referenser. |
| `csl` | Båda | `"apa.csl"` | Sökväg till CSL-stilfil för referensformatering. |
| `link-citations` | Båda | `true` / `false` | Gör litteraturhänvisningar klickbara mot källförteckningen. |
| `nocite` | Båda | `'@*'` | Inkluderar referenser i källförteckningen utan citering i löptext. |
| `biblio-title` | PDF | `"Referenser"` | Rubrik för litteraturförteckningen i PDF. |

#### EPUB-specifik metadata

| Nyckel | Format | Exempel / Standard | Beskrivning |
|--------|--------|--------------------|-------------|
| `cover-image` | EPUB | `"original/omslag.png"` | Omslagsbild (PNG/JPEG) för EPUB-boken. |
| `cover-image-alt` | EPUB | `"Bokomslag"` | Alternativtext (`alt`) för omslagsbilden. |
| `belongs-to-collection` | EPUB | `"Tekniska handböcker"` | Bokserie eller samling som dokumentet tillhör (EPUB 3). |
| `group-position` | EPUB | `1` | Position/nummer i bokserien (EPUB 3). |
| `ibooks` | EPUB | `{specified-fonts: true}` | Apple Books-specifika metadatafält i OPF. |

### Pandoc-defaults-inställningar (`config/pdf.yaml`, `config/epub.yaml`, `<fil>.pdf.yaml`, `<fil>.epub.yaml`)

Dessa inställningar motsvarar Pandocs kommandoradsflaggor och placeras i
defaults-filerna i `config/` (globalt) eller som `<fil>.pdf.yaml` /
`<fil>.epub.yaml` bredvid Markdown-filen (per dokument).

#### Gemensamma Pandoc-defaults (PDF & EPUB)

| Nyckel | Format | Exempel / Standard | Beskrivning |
|--------|--------|--------------------|-------------|
| `standalone` | Båda | `true` *(standard)* | Genererar komplett dokument med preamble/metadata och titelsida. |
| `toc` | Båda | `true` *(standard)* | Infogar automatiskt innehållsförteckning. |
| `toc-depth` | Båda | `3` | Antal rubriknivåer som tas med i innehållsförteckningen (`1`–`6`). |
| `number-sections` | Båda | `true` *(standard)* | Numrerar rubriker automatiskt (`1`, `1.1`, `1.2` osv.). |
| `number-offset` | Båda | `[0]` eller `[1, 0]` | Startvärde för sektionsnumrering. |
| `top-level-division` | Båda | `chapter` / `section` / `part` | Hur `#`-rubriker mappas i dokumentstrukturen. |
| `shift-heading-level-by` | Båda | `-1` eller `1` | Förskjuter alla rubriknivåer uppåt eller nedåt. |
| `highlight-style` | Båda | `pygments` / `kate` / `null` | Färgtema för syntaxmarkering av kodblock (`null` stänger av). |
| `citeproc` | Båda | `true` / `false` | Aktiverar Pandocs inbyggda referenshanterare (CSL). |
| `bibliography` | Båda | `["refs.bib"]` | Lista av bibliografifiler som laddas av Pandoc. |
| `csl` | Båda | `"apa.csl"` | CSL-stilfil för `citeproc`. |
| `filters` | Båda | `["filter.lua"]` | Extra Pandoc- eller Lua-filter utöver sidocs matematikfilter. |
| `template` | Båda | `"config/egen.tex"` | Sökväg till en egen Pandoc-mall. |
| `include-in-header` | Båda | `["config/header.tex"]` *(PDF)* | Lista av filer som infogas i dokumenthuvudet/preamblen. |
| `include-before-body` | Båda | `["forord.tex"]` | Lista av filer som infogas direkt före brödtexten. |
| `include-after-body` | Båda | `["kolofon.tex"]` | Lista av filer som infogas direkt efter brödtexten. |
| `variables` | Båda | `{fontsize: 11pt}` | Mallvariabler som gäller enbart för detta utdataformat. |
| `metadata` | Båda | `{toc-title: "Innehåll"}` | Metadatafält som gäller enbart för detta utdataformat. |
| `resource-path` | Båda | `[".", "bilder"]` | Extra sökvägar där Pandoc letar efter bilder och resurser. |
| `strip-comments` | Båda | `true` / `false` | Tar bort HTML-kommentarer ur Markdown-källan. |
| `dpi` | Båda | `96` | DPI för bildskalning när explicita bildmått saknas. |

#### PDF-specifika defaults (`config/pdf.yaml` och `<fil>.pdf.yaml`)

| Nyckel | Standard i sidoc | Beskrivning |
|--------|------------------|-------------|
| `pdf-engine` | `xelatex` | LaTeX-/PDF-motor (`xelatex`, `lualatex`, `pdflatex`, `tectonic`, m.fl.). |
| `pdf-engine-opts` | *(ej satt)* | Lista av extra flaggor till PDF-motorn (t.ex. `["-shell-escape"]`). |
| `listings` | `false` | Använder LaTeX-paketet `listings` i stället för Pandocs `Highlighting` för kodblock. |
| `cite-method` | `citeproc` | Referensmotor för LaTeX (`citeproc`, `natbib` eller `biblatex`). |

#### EPUB-specifika defaults (`config/epub.yaml` och `<fil>.epub.yaml`)

| Nyckel | Standard i sidoc | Beskrivning |
|--------|------------------|-------------|
| `to` | `epub3` | Utdataformat (`epub3` eller `epub2`). |
| `epub-chapter-level` | `2` | Rubriknivå (`1`–`6`) där Pandoc delar upp EPUB i separata XHTML-kapitel. |
| `css` | `["config/epub.css"]` | Lista av CSS-stilmallar som bäddas in i EPUB-filen. |
| `epub-cover-image` | *(ej satt)* | Sökväg till omslagsbild för EPUB-boken. |
| `epub-embed-font` | *(ej satt)* | Lista av typsnittsfiler (`.ttf`, `.otf`, `.woff`) som bäddas in i EPUB-arkivet. |
| `epub-metadata` | *(ej satt)* | Sökväg till en extern Dublin Core XML-fil för EPUB-metadata. |
| `epub-subdirectory` | `EPUB` | Namn på innehållskatalogen inne i EPUB-arkivet. |
| `epub-title-page` | `true` | Styr om en automatisk titelsida genereras i EPUB (`true`/`false`). |

---

## Praktiska konfigurationsrecept

### Recept 1: Engelskt dokument i ett svenskspråkigt projekt

Behåll `lang: sv` i `config/metadata.yaml` och lägg helt enkelt till `lang: en`
i YAML-frontmatter (eller i `<fil>.yaml`) för den engelska filen.

### Recept 2: Längre rapport eller bok med kapitel

Skapa en sidecar-fil `original/bok.yaml`:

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

Och `original/bok.epub.yaml`:

```yaml
epub-chapter-level: 1
```

### Recept 3: Enkel anteckning utan innehållsförteckning eller numrering

Skapa `original/anteckning.pdf.yaml` och `original/anteckning.epub.yaml` med:

```yaml
toc: false
number-sections: false
```

### Recept 4: En- eller tvåkolumnslayout i PDF

För att sätta ett dokument i **två kolumner** i PDF (XeLaTeX) anger du
`classoption` med `twocolumn` – antingen inline i `.md`-filens frontmatter, i
sidecar-filen `<fil>.yaml` eller globalt i `config/metadata.yaml`:

```yaml
classoption:
  - twocolumn
```

Om du har satt `twocolumn` globalt i `config/metadata.yaml` men vill ha
**en kolumn** i ett enskilt dokument skriver du över den i det dokumentets
frontmatter eller `<fil>.yaml`:

```yaml
classoption:
  - onecolumn
```

> **Tips:** Du kan kombinera flera klassalternativ i samma lista, till exempel
> `classoption: [twocolumn, twoside]` (eller `landscape` i `geometry` för
> liggande A4 med två kolumner). Inställningen påverkar enbart PDF; EPUB
> anpassar sig automatiskt efter skärmens och e-boksläsarens kolumnval.

### Recept 5: Bygg bara PDF eller bara EPUB (`formats`)

Om ett dokument eller en bok bara ska renderas till ett av formaten anger du
`formats` i YAML-frontmatter, `<fil>.yaml`, `book.yaml` eller globalt i
`config/metadata.yaml`:

```yaml
formats:
  - pdf
```

(Eller kortform: `formats: [pdf]` / `formats: epub`.) Både `sidoc-render` och
`sidocd` hoppar då över det andra formatet.

### Recept 6: Justera matematikstorleken i EPUB

Öppna `config/math.env` och ändra `MATH_CSS_SCALE` (till exempel från `0.45`
till `0.40` för något mindre formler, eller `0.50` för större). Om `sidocd`
körs triggas en ny rendering automatiskt.

---

# Flerkapitelsböcker och större arbeten (`book.yaml`)

När du skriver ett större dokument – till exempel en bok, teknisk handbok eller
rapport med många kapitel – är det ofta bekvämt att dela upp texten i flera
Markdown-filer (en fil per kapitel eller i underkataloger).

I `sidoc` gör du detta genom att placera filerna i en egen underkatalog under
`original/` och lägga till en manifestfil med namnet **`book.yaml`**.

## Så fungerar bokläget

- **Utan `book.yaml`:** Varje `.md`-fil i en mapp renderas 1-till-1 till en
  egen `.epub` och `.pdf`.
- **Med `book.yaml`:** Hela katalogen (inklusive eventuella underkataloger)
  behandlas som **ett enda sammanslaget verk**. De enskilda kapitelfilerna
  renderas inte var för sig, utan sammanfogas i angiven ordning till en gemensam
  EPUB och PDF (t.ex. `original/min-bok/book.yaml` $\rightarrow$
  `rendered/min-bok.epub` och `rendered/min-bok.pdf`).
- **Korsreferenser mellan kapitel:** Rubrik-ID:n (`{#min-sektion}`) och
  innehållsförteckning delas över hela boken, så du kan länka fritt mellan
  kapitel (`[se kapitel 2](#struktur)`). Använd gärna kapitelunika fotnotsnamn
  (t.ex. `[^kap1-1]`) eller inline-fotnoter (`^[Text]`).

## Katalogstruktur och medföljande exempelbok

Projektet innehåller en färdig exempelbok i `original/example-book/` som du kan
utgå ifrån:

```text
original/
  example-book/
    book.yaml                # Manifest och gemensam metadata för boken
    book.epub.yaml           # Valfri EPUB-defaults (t.ex. epub-chapter-level: 1)
    book.pdf.yaml            # Valfri PDF-defaults (t.ex. top-level-division)
    01-inledning.md          # Kapitel 1
    02-kapitelstruktur.md    # Kapitel 2
    chapters/
      03-bilaga.md           # Kapitel 3 i en underkatalog
```

## Steg-för-steg: skapa en ny bok

1. Skapa en underkatalog i `original/`, t.ex. `original/min-bok/`.
2. Skapa dina kapitelfiler (`01-inledning.md`, `02-metod.md` osv., gärna i
   undermappar som `chapters/` om boken är stor). Låt varje kapitel börja med
   en `#`-rubrik.
3. Skapa `original/min-bok/book.yaml` med bokens metadata och (valfritt)
   kapitelordning.
4. *(Valfritt)* Lägg till `book.epub.yaml` (t.ex. `epub-chapter-level: 1` så
   att varje `#`-kapitel blir en egen XHTML-fil i EPUB) och/eller
   `book.pdf.yaml`.
5. Rendera manuellt eller låt `bin/sidocd` sköta bygget automatiskt:

```bash
# Alla tre sätten renderar hela boken till rendered/example-book.{epub,pdf}:
./bin/sidoc-render original/example-book/book.yaml
./bin/sidoc-render original/example-book
./bin/sidoc-render original/example-book/01-inledning.md
```

## Förteckning över YAML-inställningar i `book.yaml`

`book.yaml` fungerar både som **bokmanifest** (läses av `sidoc-render` och
`sidocd`) och som **gemensam metadatafil** (`--metadata-file` till Pandoc).
Alla metadata- och mallinställningar från avsnittet *Sammanställning av alla
YAML-inställningar* fungerar alltså direkt i `book.yaml`.

### Bokspecifika nycklar (`sidoc`)

| Nyckel | Obligatorisk | Standardvärde | Beskrivning |
|--------|--------------|---------------|-------------|
| `chapters` | Nej | Alla `*.md` rekursivt i alfabetisk ordning | YAML-lista med relativa sökvägar (från bokmappen) till kapitelfilerna i önskad ordning, t.ex. `01-inledning.md` eller `chapters/03-bilaga.md`. |
| `output` | Nej | Bokmappens namn | Anpassat utdatanamn utan filändelse. Exempel: `output: handbok-v2` i `original/min-bok/book.yaml` skapar `rendered/handbok-v2.epub` och `rendered/handbok-v2.pdf`. |

### Vanliga metadata- och layoutnycklar i `book.yaml`

| Nyckel | Format | Exempel | Beskrivning |
|--------|--------|---------|-------------|
| `title` | Båda | `"Min bok"` | Bokens huvudtitel (visas på titelsidan i både PDF och EPUB). |
| `subtitle` | Båda | `"Del I–III"` | Undertitel på titelsidan. |
| `author` | Båda | `["Förnamn Efternamn"]` | Författare (sträng eller lista). |
| `date` | Båda | `"2026-12-30"` | Utgivnings- eller dokumentdatum. |
| `lang` | Båda | `sv` / `en` | Språkkod (BCP-47) för avstavning, rubriker och metadata. |
| `rights` | EPUB | `"© 2026 Författaren"` | Upphovsrätt / licens. |
| `publisher` | EPUB | `"Eget förlag"` | Utgivare. |
| `identifier` | EPUB | `"urn:isbn:..."` | ISBN/URN/UUID för boken. |
| `keywords` | Båda | `[handbok, sidoc]` | Nyckelord i metadata. |
| `abstract` | Båda | `\|` *(flerradsblock)* | Sammanfattning / baksidestext på titelsidan. |
| `cover-image` | EPUB | `"omslag.png"` | Omslagsbild för EPUB (relativt bokmappen). |
| `documentclass` | PDF | `report` / `book` | LaTeX-dokumentklass. |
| `classoption` | PDF | `[twoside, openany]` | Klassalternativ för PDF (t.ex. `twocolumn`, `twoside`). |
| `papersize` | PDF | `a4` / `a5` | Pappersformat i PDF. |
| `fontsize` | PDF | `10pt` / `11pt` | Basstorlek i PDF. |
| `geometry` | PDF | `["margin=2.5cm"]` | Marginaler i PDF. |

### Valfria sidecar-filer i bokmappen

| Fil | Laddas som | Typisk användning |
|-----|------------|-------------------|
| `book.pdf.yaml` | `--defaults` (enbart PDF) | `top-level-division: chapter`, `toc-depth: 2`, egen `include-in-header`. |
| `book.epub.yaml` | `--defaults` (enbart EPUB) | `epub-chapter-level: 1`, `epub-cover-image`, egen `css`. |

### Färdig mall för `book.yaml`

```yaml
title: "Sidoc Exempelbok"
subtitle: "En flerkapitelsbok byggd med book.yaml"
author:
  - "Förnamn Efternamn"
date: "2026-12-30"
lang: sv
rights: "© 2026 Förnamn Efternamn"
abstract: |
  Kort sammanfattning som visas på titelsidan i både PDF och EPUB.

documentclass: report
papersize: a4
fontsize: 10pt

chapters:
  - 01-inledning.md
  - 02-kapitelstruktur.md
  - chapters/03-bilaga.md
```

## Realtidsövervakning av bokmappar och underkataloger

Bakgrundsdemonen `bin/sidocd` övervakar `original/` och **alla underkataloger
rekursivt** via Linux `inotify` (och lägger automatiskt till nya bevakningar om
du skapar nya undermappar medan demonen körs):

- Sparar du en kapitelfil (även djupt nere i en underkatalog som
  `original/example-book/chapters/03-bilaga.md`), eller redigerar `book.yaml`,
  `book.pdf.yaml`, `book.epub.yaml`, en lokal CSS/TeX-fil eller en bild inuti
  bokmappen, letar demonen automatiskt upp närmaste `book.yaml` uppåt i
  katalogträdet och köar **ett** samlat render-jobb för hela boken.
- Vid uppstart (`scan_md_recursive`) jämför demonen senaste ändringstid bland
  alla filer i bokmappen mot `rendered/<bok>.epub` och `rendered/<bok>.pdf`.

---

# Styrning av bakgrundsdemonen (`bin/sidocd`)

Bakgrundsdemonen `bin/sidocd` är skriven i ren C11 och styr hela den
automatiska övervakningen.

## Kommandoradsflaggor

| Flagga | Lång form | Standardvärde | Beskrivning |
|--------|-----------|---------------|-------------|
| `-i <dir>` | `--input <dir>` | `./original` | Källkatalog med Markdown-filer som övervakas rekursivt. |
| `-o <dir>` | `--output <dir>` | `./rendered` | Målkatalog för genererade `.epub`- och `.pdf`-filer. |
| `-c <dir>` | `--config <dir>` | `./config` | Konfigurationskatalog. Ändringar här triggar omrendering av alla `.md`-filer. |
| `-r <path>` | `--renderer <path>` | `./bin/sidoc-render` | Sökväg till det körbara render-skriptet. |
| `-d` | `--daemon` | *(av)* | Kör som riktig Unix-bakgrundsdemon (dubbel-`fork`, `setsid`, omdirigering av stdin/stdout/stderr). |
| `-p <file>` | `--pidfile <file>` | `/tmp/sidocd.pid` | PID-fil som skapas i demonläge och tas bort vid ren avslutning. |
| `-l <file>` | `--logfile <file>` | `/tmp/sidocd.log` | Loggfil för stdout/stderr i demonläge. |
| `-j <N>` | `--jobs <N>` | `2` | Maximalt antal parallella render-processer (giltigt intervall: `1`–`32`). |
| | `--debounce <ms>` | `300` | Debounce-fönster i millisekunder före start av rendering (giltigt intervall: `0`–`60000`). |
| | `--no-initial` | *(av)* | Hoppa över den inledande genomsökningen av ouppdaterade filer vid uppstart. |
| `-v` | `--version` | | Visar version (från `VERSION`) och avslutar. |
| `-h` | `--help` | | Visar hjälptext och avslutar. |

## Hur övervakning, debounce och jobbkön fungerar

- **Inledande genomsökning:** Vid start (om inte `--no-initial` angetts) går
  `sidocd` rekursivt igenom `original/` och köar varje fristående `.md`-fil och
  varje `book.yaml`-bok som saknar motsvarande `.epub` eller `.pdf`, eller där
  källfilerna (inklusive sidecar-filer, bokresurser eller globala filer i
  `config/`) har nyare modifieringstid (`mtime`) än utdatafilerna.
- **Dynamiska underkataloger:** Skapar du nya underkataloger i `original/`
  medan demonen körs läggs nya `inotify`-bevakningar till automatiskt, och
  borttagning av en kapitelfil i en bokmapp triggar automatisk omrendering av
  boken.
- **Ignorerade temporärfiler:** Demonen ignorerar automatiskt redigerarnas
  temporär- och säkerhetskopiefiler: filer som börjar med `.` eller `#`, samt
  filer som slutar med `~`, `.swp`, `.tmp` eller `.part`.
- **Debounce och kollisionsskydd:** Varje fil har tre möjliga tillstånd i
  jobbkön:
  - `PENDING` – väntar ut debounce-fönstret (standard 300 ms). Nya sparningar
    flyttar fram tidsfristen så att en hel sparsvit ger en enda rendering.
  - `RUNNING` – ett `sidoc-render`-jobb körs för filen.
  - `DIRTY` – filen ändrades igen medan den redan höll på att renderas; när den
    pågående renderingen avslutas schemaläggs automatiskt en ny rendering.
- **Signaler och ren nedstängning:** Vid `SIGINT` (Ctrl+C i förgrunden) eller
  `SIGTERM` (`kill <pid>`) slutar demonen ta emot nya jobb, väntar in pågående
  barnprocesser, stänger resurser och tar bort PID-filen.

---

# Markdown-syntax och inline-LaTeX

`sidoc` använder Pandoc 3 med tilläggen
`markdown+raw_html+tex_math_dollars+yaml_metadata_block`. Det innebär att du har
tillgång till full Pandoc-Markdown för struktur och formatering (som fungerar i
**både PDF och EPUB**), kombinerat med inline-symboler via `$...$` samt
PDF-specifika LaTeX-kommandon när du behöver finstyra sidbrytningar eller
bilagor.

## Markdown-taggar (PDF & EPUB)

### Rubriker, ID:n och onumrerade avsnitt

Använd `#` till `######` för rubriknivå 1–6. Med Pandoc-attribut inom `{...}`
kan du sätta egna ankare för korsreferenser eller undanta en enskild rubrik
från numrering:

```markdown
# Huvudrubrik
## Underrubrik {#eget-id}
# Bilaga {.unnumbered}

Se även [underrubriken](#eget-id).
```

### Textformatering (betoning, fetstil, kursiv m.m.)

| Markdown | Betydelse | Resultat |
|----------|-----------|----------|
| `*förstärkt*` eller `_förstärkt_` | Betoning (*emphasis* / kursiv) | *förstärkt* |
| `**extra förstärkt**` eller `__extra förstärkt__` | Stark betoning (*strong* / fetstil) | **extra förstärkt** |
| `***fet och kursiv***` | Kombinerad fetstil och kursiv | ***fet och kursiv*** |
| `~~genomstruken~~` | Genomstruken text (*strikeout*) | ~~genomstruken~~ |
| `` `inline-kod` `` | Monospace / kod i löptext | `inline-kod` |
| `H~2~O` | Nedsänkt (*subscript*) | H~2~O |
| `2^10^` | Upphöjt (*superscript*) | 2^10^ |

### Listor, indentering, citat och linjer

Indentering (normalt **2 eller 4 mellanslag**) styr hur undernivåer och
fortsättningsstycken kopplas till sin föräldrapunkt i Pandoc Markdown:

```markdown
- Första punkten
  - Underpunkt (indragen 2–4 mellanslag)
  - Ännu en underpunkt
- Andra punkten

    Ett extra stycke som hör till andra punkten (indraget 4 mellanslag).

1. Numrerad punkt 1
   1. Nästlad numrerad punkt
   2. Ytterligare en punkt
2. Numrerad punkt 2

- [x] Avklarad uppgift
- [ ] Kvarvarande uppgift
```

- **Citatblock:** inleds med `> ` i början av raden (kan nästlas med `>> `).
- **Horisontell skiljelinje:** `---` på en egen rad med tom rad före och efter.

### Hur kolon (`:`) används i Pandoc Markdown

Tecknet `:` har flera viktiga roller i Pandoc Markdown:

1. **Definitionslistor:** En term på en rad följd av `: ` (kolon + mellanslag)
   på nästa rad. Fortsättningsstycken dras in med 4 mellanslag:

   ```markdown
   Sidoc
   : Ett lokalt publiceringssystem från Markdown till EPUB och PDF.

       Kan ha flera stycken om de dras in med 4 mellanslag.

   Sidecar-fil
   : En valfri `.yaml`-fil placerad bredvid `.md`-filen.
   ```

2. **Kolumnjustering i tabeller:** Placeringen av `:` i skiljeraden styr
   justeringen (`:---` vänster, `:---:` centrerad, `---:` höger).
3. **Tabellrubrik (caption):** En rad som börjar med `: ` direkt under (eller
   över) en tabell blir tabellens rubrik.
4. **Fenced Divs (`:::`):** Tre eller fler kolon skapar namngivna block för
   egen CSS eller filter (t.ex. `::: {.obs}` ... `:::`).
5. **YAML-nyckel–värde (`nyckel: värde`):** Används i YAML-frontmatter,
   sidecar-filer, `book.yaml` och `config/*.yaml`.

### Länkar, bilder och fotnoter

```markdown
# Länk och bild med breddattribut
[Pandocs manual](https://pandoc.org/MANUAL.html)
![Systemöversikt](bilder/arkitektur.png){width=75%}

# Inline-fotnot och namngiven fotnot
Här finns en kort fotnot^[Direkt inline-fotnot.].
Här finns en längre fotnot[^detalj].

[^detalj]: Förklaringen kan ligga längre ner i dokumentet och
    sträcka sig över flera rader.
```

> **Bildsökvägar (`--resource-path`):** Relativa bildsökvägar löses automatiskt
> i ordning mot dokumentets egen mapp (och i bokläge även kapitlets mapp samt
> bokens rotmapp) och projektroten. Lägg därför gärna bilder i en undermapp
> `bilder/` bredvid `.md`-filen eller i bokmappen.

#### Länkar mellan Markdown-filer (`.md`)

Pandoc-filtret `src/md_links.lua` hanterar lokala länkar till andra `.md`-filer
automatiskt så att samma källtext fungerar i både GitHub/editorer, PDF och EPUB:

| Länktyp | PDF (`md-links: auto`) | EPUB (`md-links: auto`) |
|---------|------------------------|-------------------------|
| **Inom samma bok (`book.yaml`)**, t.ex. `[Bilaga](chapters/03-bilaga.md)` eller `[Detaljer](../01-inledning.md#detaljer)` | Intern klickbar `#ankare`-länk (till `#fragment`, annars kapitlets första rubrik-ID eller reservankare) | Intern klickbar `#ankare`-länk |
| **Till ett annat dokument**, t.ex. `[Manual](../manual-en.md)` eller kapitel i en annan bok (`../annan-bok/01.md`) | Relativ länk till målfilens renderade `.pdf` (respekterar `book.yaml` och eventuell `output:`) | Avlindas till ren text (bevarar löptexten och håller EPUB-paketet giltigt) |
| **Trasig lokal `.md`-länk** (filen saknas) | Varning på `stderr` + avlindas till ren text | Varning på `stderr` + avlindas till ren text |
| **Extern webbadress** (`https://.../README.md`) | Oförändrad | Oförändrad |

Beteendet för korsdokumentlänkar kan styras via metadatanyckeln `md-links` i
YAML-frontmatter, sidecar-fil, `book.yaml` eller `config/metadata.yaml`:

- **`auto`** *(standard)*: enligt tabellen ovan.
- **`unwrap`**: behåller interna boklänkar som klickbara `#`-ankare, men
  avlindar korsdokumentlänkar till ren text även i PDF (praktiskt när en PDF
  distribueras fristående utan syskonfiler).
- **`keep`**: stänger av omskrivning av `.md`-länkar.

### Kodblock med syntaxmarkering

Omslut kodblock med tre backticks och ange språk för syntaxmarkering. Med
`.numberLines` får du radnummer:

````markdown
```python {.numberLines startFrom="1"}
def hej(namn: str) -> str:
    return f"Hej {namn}!"
```
````

### Tabeller med vänster-, center- och högerjustering

Pipe-tabeller styr kolumnjusteringen med kolon (`:`) i skiljeraden och kan
följas av en tabellrubrik med `:`:

```markdown
| Vänsterjusterad | Centrerad | Högerjusterad |
|:----------------|:---------:|--------------:|
| Text A          |   Mitten  |          12,5 |
| Text B          |   Kort    |       1 024,0 |

: Exempeltabell med vänster-, center- och högerjustering.
```

Så här renderas tabellen ovan i både PDF och EPUB:

| Vänsterjusterad | Centrerad | Högerjusterad |
|:----------------|:---------:|--------------:|
| Text A          |   Mitten  |          12,5 |
| Text B          |   Kort    |       1 024,0 |

: Exempeltabell med vänster-, center- och högerjustering.

### Fenced Divs, Spans och rå HTML

- **Fenced Divs och Spans** (`::: {.klass}` och `[text]{.klass}`) låter dig
  märka block eller text för egen CSS-styling i EPUB (via `config/epub.css`
  eller sidecar-CSS).
- **Rå HTML** (t.ex. `<kbd>Ctrl</kbd>+<kbd>C</kbd>` eller `<br>`) fungerar
  direkt i EPUB eftersom `raw_html` är aktiverat, men ignoreras normalt i PDF.

---

## Inline-LaTeX och dokumentkommandon (främst PDF)

Du kan skriva råa LaTeX-kommandon direkt i Markdown-texten. I **PDF** skickas
de rakt vidare till XeLaTeX; i **EPUB** ignoreras de automatiskt av Pandoc utan
att orsaka fel.

### Vanliga LaTeX-kommandon i textflödet

| Kommando | Effekt i PDF (XeLaTeX) | Effekt i EPUB |
|----------|------------------------|---------------|
| `\newpage` | Tvingar en ny sida direkt. | Ignoreras |
| `\clearpage` | Ny sida och skriver ut eventuella väntande figurer/tabeller först. | Ignoreras |
| `\appendix` | Växlar efterföljande `#`-rubriker till bilagenumrering (`A`, `B`, `C`, …). | Ignoreras |
| `\tableofcontents` | Infogar innehållsförteckning på aktuell plats (om `toc: false`). | Ignoreras |
| `\listoffigures` | Infogar figurförteckning på aktuell plats. | Ignoreras |
| `\listoftables` | Infogar tabellförteckning på aktuell plats. | Ignoreras |
| `\frontmatter` / `\mainmatter` / `\backmatter` | Växlar sidnumrering och struktur (för `documentclass: book`). | Ignoreras |
| `\vspace{1cm}` / `\hspace{1em}` | Lägger in manuellt vertikalt eller horisontellt mellanrum. | Ignoreras |
| `\noindent` | Stänger av styckeindrag för aktuellt stycke. | Ignoreras |
| `\thispagestyle{empty}` | Döljer sidhuvud och sidfot på den aktuella sidan. | Ignoreras |

### Exempel: Bilagor med `\appendix`

```markdown
\appendix

# Tekniska specifikationer

Detta kapitel blir **Bilaga A** i PDF.
```

> **Tips om formatspecifika råblock:** Om du vill skicka ett helt block enbart
> till PDF eller enbart till EPUB använder du Pandocs raw attribute-block:
> ```` ```{=latex} ... ``` ```` (bara PDF) respektive ```` ```{=html} ... ``` ````
> (bara EPUB).

---

## Vanliga inline-symboler och pilar via `$...$` (PDF & EPUB)

Alla TeX-uttryck inom `$...$` renderas av XeLaTeX i PDF och som transparenta
PNG-bilder i EPUB – de fungerar alltså i **båda formaten**.

### Pilar

| Kod | Resultat | Kod | Resultat |
|-----|----------|-----|----------|
| `$\leftarrow$` | $\leftarrow$ | `$\Leftarrow$` | $\Leftarrow$ |
| `$\rightarrow$` | $\rightarrow$ | `$\Rightarrow$` | $\Rightarrow$ |
| `$\leftrightarrow$` | $\leftrightarrow$ | `$\Leftrightarrow$` | $\Leftrightarrow$ |
| `$\longleftarrow$` | $\longleftarrow$ | `$\longrightarrow$` | $\longrightarrow$ |
| `$\hookleftarrow$` | $\hookleftarrow$ | `$\mapsto$` | $\mapsto$ |
| `$\uparrow$` | $\uparrow$ | `$\downarrow$` | $\downarrow$ |

### Operatorer, relationer och vanliga symboler

| Kod | Resultat | Kod | Resultat |
|-----|----------|-----|----------|
| `$\pm$` | $\pm$ | `$\approx$` | $\approx$ |
| `$\times$` | $\times$ | `$\neq$` | $\neq$ |
| `$\cdot$` | $\cdot$ | `$\leq$` / `$\geq$` | $\leq$ / $\geq$ |
| `$\div$` | $\div$ | `$\equiv$` | $\equiv$ |
| `$\in$` / `$\notin$` | $\in$ / $\notin$ | `$\subset$` | $\subset$ |
| `$\cup$` / `$\cap$` | $\cup$ / $\cap$ | `$\forall$` / `$\exists$` | $\forall$ / $\exists$ |
| `$\infty$` | $\infty$ | `$\partial$` / `$\nabla$` | $\partial$ / $\nabla$ |
| `$90^\circ$` | $90^\circ$ | `$\alpha, \beta, \gamma, \Delta, \lambda, \pi, \Sigma, \Omega$` | $\alpha, \beta, \gamma, \Delta, \lambda, \pi, \Sigma, \Omega$ |

---

# Matematikstöd (TeX och MathML)

`sidoc` stödjer två sätt att skriva matematik i samma dokument och kombinerar
dem sömlöst i både EPUB och PDF.

## TeX-matematik

- **Inline:** Omslut uttrycket med enkla dollartecken, t.ex. `$E = mc^2$` som
  blir $E = mc^2$.
- **Display (centrerat block):** Omslut uttrycket med dubbla dollartecken:

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

## Presentation MathML

Du kan även bädda in rå Presentation MathML direkt i Markdown-texten:

- **Inline:** `<math xmlns="http://www.w3.org/1998/Math/MathML">...</math>`
  (utan `display="block"`), till exempel:
  <math xmlns="http://www.w3.org/1998/Math/MathML"><mrow><msup><mi>a</mi><mn>2</mn></msup><mo>+</mo><msup><mi>b</mi><mn>2</mn></msup><mo>=</mo><msup><mi>c</mi><mn>2</mn></msup></mrow></math>.
- **Display:** Ange attributet `display="block"` på `<math>`-elementet.

`src/mathml2tex.py` stödjer bland annat grundelement (`<mi>`, `<mn>`, `<mo>`,
`<mtext>`, `<mspace>`, `<mrow>`, `<mstyle>`, `<mpadded>`, `<semantics>`),
bråk och rötter (`<mfrac>`, `<msqrt>`, `<mroot>`), index och exponenter
(`<msup>`, `<msub>`, `<msubsup>`, `<mmultiscripts>`), över- och undertecken
(`<mover>`, `<munder>`, `<munderover>`), matriser och parenteser
(`<mtable>`, `<mtr>`, `<mtd>`, `<mfenced>`) samt Unicode-till-LaTeX-mappning
för grekiska bokstäver och matematiska operatorer.

---

# Diagramstöd (Graphviz, Mermaid och PlantUML)

`sidoc` har inbyggt stöd för textbaserade diagram direkt i Markdown via
Pandoc-filtret `src/diagram_to_img.lua` och hjälpskriptet
`src/render_diagram.py`.

## Hur diagramrenderingen fungerar

När du skriver ett fenced code block med en diagramklass (t.ex. `dot` eller
`mermaid`) omvandlar `sidoc` blocket automatiskt:

- **I PDF (XeLaTeX):** Diagrammet renderas till **vektor-PDF** för knivskarp
  typografi och linjer i valfri zoomnivå.
- **I EPUB 3:** Diagrammet renderas till högupplöst **PNG** (standard 300 DPI,
  kan styras med `DIAGRAM_DPI` i `config/math.env`) och deduplikerat i
  EPUB-arkivet.
- **SHA-256-cache:** Alla renderade diagram cachas i `.cache/diagrams/` (kan
  flyttas med `SIDOC_DIAGRAM_CACHE`). Oförändrade diagram renderas inte om.
- **Attribut på kodblocket:** Du kan ange `caption`, `width` och `height`
  direkt på blocket, t.ex. ```` ```{.dot caption="Arkitektur" width="80%"} ````.

## Graphviz (`dot`, `graphviz`, `neato`, `fdp`, `circo`, `twopi`)

**Graphviz** är ett snabbt, helt lokalt C-verktyg utan webbläsarberoende som
lämpar sig utmärkt för arkitekturskisser, flödesscheman, beroendeträd och
nätverksgrafer.

| Kodblocksklass | Layoutmotor | Bäst lämpad för |
|----------------|-------------|-----------------|
| `dot` / `graphviz` | `dot` | Riktade grafer, hierarkier och flödesscheman |
| `neato` | `neato` | Oriktade nätverksgrafer (fjädermodell) |
| `fdp` | `fdp` | Större oriktade grafer och kluster |
| `circo` | `circo` | Cirkulära och cykliska strukturer |
| `twopi` | `twopi` | Radiella trädstrukturer |

### Exempel med Graphviz

````markdown
```{.dot caption="Byggflöde i sidoc" width="85%"}
digraph G {
  rankdir=LR;
  node [shape=box, style=rounded];
  Markdown -> Pandoc;
  Pandoc -> EPUB;
  Pandoc -> PDF;
}
```
````

Så här renderas diagrammet ovan skarpt i både PDF och EPUB:

```{.dot caption="Byggflöde i sidoc" width="85%"}
digraph G {
  rankdir=LR;
  node [shape=box, style=rounded];
  Markdown -> Pandoc;
  Pandoc -> EPUB;
  Pandoc -> PDF;
}
```

## Mermaid (`mermaid`)

**Mermaid** är ett populärt textbaserat diagramspråk med mycket kompakt syntax
för bland annat flödesscheman (`flowchart`), sekvensdiagram
(`sequenceDiagram`), tillståndsdiagram (`stateDiagram-v2`), klassdiagram
(`classDiagram`) och ER-diagram (`erDiagram`).

### Så fungerar Mermaid lokalt

Eftersom Mermaid använder webbläsarens SVG/CSS-motor för textmätning och
layout krävs CLI-verktyget **`mmdc`** (`@mermaid-js/mermaid-cli`), som kör en
headless Chromium i bakgrunden och exporterar transparent PNG eller vektor-PDF:

```bash
# Installera Mermaid CLI globalt (kräver Node.js / npm)
npm install -g @mermaid-js/mermaid-cli
```

Så snart `mmdc` finns i `PATH` aktiveras ```` ```mermaid ```` automatiskt i
`sidoc` – och tack vare `.cache/diagrams/` körs `mmdc` bara när ett diagram
faktiskt ändras. Om `mmdc` saknas på systemet skrivs ett tydligt felmeddelande
till `rendered/<namn>.err`.

### Exempel med Mermaid

````markdown
```{.mermaid caption="Sekvensflöde i sidocd" width="80%"}
sequenceDiagram
  Editor->>sidocd: Sparar fil (.md / book.yaml)
  sidocd->>sidoc-render: Startar jobb efter debounce
  sidoc-render->>rendered: Skriver EPUB och PDF atomiskt
```
````

## PlantUML (`plantuml`)

Om `plantuml` finns installerat i `PATH` stöder `sidoc` även ```` ```plantuml ````-block
på samma sätt (vektor-PDF i PDF och PNG i EPUB, cachat i `.cache/diagrams/`).

## Jämförelse: Graphviz kontra Mermaid

| Egenskap | Graphviz (`dot`) | Mermaid (`mermaid`) |
|----------|------------------|---------------------|
| Externt verktyg | `dot` (Graphviz, C-binär) | `mmdc` (Node.js + headless Chromium) |
| Renderingshastighet | Millisekunder | ~1–2 sekunder per nytt diagram (cachas) |
| Styrka | Grafer, träd, arkitektur, exakt nodlayout | Sekvensdiagram, flöden, UML, tillstånd |
| Utdata i `sidoc` | Vektor-PDF (PDF) & 300 DPI PNG (EPUB) | Vektor-PDF (PDF) & högupplöst PNG (EPUB) |

---

# Testning och felsökning

## Köra testsviten

```bash
make test
```

Testsviten i `tests/run_tests.sh` verifierar fem delar:

1. Enhetstester för `src/mathml2tex.py`.
2. Direkt rendering av `original/example.md` till både EPUB (inklusive kontroll
   av inbäddade PNG-bilder, metadata och att inga råa `<math>`-taggar finns
   kvar) och PDF (`%PDF-`-huvud).
3. Sidecar-konfiguration och språkbyte (`lang: en`).
4. Flerkapitelsbok (`original/example-book/book.yaml`) med verifiering av TOC,
   kapitelnumrering, titelsida, underkatalogkapitel och PDF.
5. Fullständigt end-to-end-test av C11-demonen `bin/sidocd -d` med automatisk
   rendering av både enskilda filer och flerkapitelsböcker i nästlade
   underkataloger samt ren nedstängning via `SIGTERM`.

## Felloggar i `rendered/` (`<namn>.err`)

Om en rendering misslyckas (t.ex. på grund av ett LaTeX-fel, saknad
kapitelfil i `book.yaml`, ogiltig `formats`-inställning eller ett diagramfel)
skriver `sidoc-render` alla felmeddelanden till en fil med samma basnamn och
ändelsen **`.err`** i utdatakatalogen (t.ex. `rendered/rapport.err` eller
`rendered/example-book.err`).

- Befintliga fungerande `.epub`- och `.pdf`-filer i `rendered/` skrivs aldrig
  över vid fel.
- Så fort dokumentet renderas igen och går igenom utan fel **tas `.err`-filen
  bort automatiskt**.

## Vanliga felsökningssteg

- **Flerkapitelsbok renderas inte som en bok:** Kontrollera att filen heter
  exakt `book.yaml` (små bokstäver) och ligger i bokens underkatalog under
  `original/`. Om du anger `chapters:` i `book.yaml`, kontrollera att alla
  relativa filsökvägar finns. Använd unika fotnotsnamn per kapitel (t.ex.
  `[^kap1-1]`) eller inline-fotnoter (`^[Text]`) så att fotnoter inte krockar
  mellan kapitel.
- **Inget händer när jag sparar:** Kontrollera att filen har filändelsen `.md`
  (inte t.ex. `.txt` eller `.md~`) och att demonen verkligen körs. Läs loggen
  med `tail -f /tmp/sidocd.log`.
- **PDF misslyckas men EPUB lyckas (eller tvärtom):** Kör
  `./bin/sidoc-render original/<fil>.md` direkt i terminalen för att se exakt
  felmeddelande från `pandoc` eller `xelatex`. Befintliga fungerande filer i
  `rendered/` skrivs aldrig över vid fel.
- **Saknat typsnitt i XeLaTeX:** Kontrollera installerade systemtypsnitt med
  `fc-list` och uppdatera `mainfont`, `sansfont`, `monofont` eller `mathfont` i
  `config/metadata.yaml` (eller per dokument i `<fil>.yaml`/frontmatter).
- **Felaktiga eller dubbla nummer (t.ex. `1.`) i EPUB:s innehållsförteckning:**
  Kontrollera att `number-sections: true` är satt i `config/epub.yaml` (eller i
  `<fil>.epub.yaml`) samt att `config/epub.css` inkluderas (eller att din egen
  CSS sätter `nav#toc ol, ol.toc { list-style-type: none; }`).
- **Matematik-PNG ser konstig ut eller gammal cache misstänks:** Kör
  `rm -rf .cache/math` (eller `make clean && make`) och rendera om filen.
