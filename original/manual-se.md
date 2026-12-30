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
  Denna manual dokumenterar arkitektur, installation, daglig användning och
  framför allt hur konfigurationer är uppbyggda och styrs i sidoc. Här
  beskrivs konfigurationshierarkin i tre nivåer, alla globala filer i
  config/, per-dokument-styrning via sidecar-filer och YAML-frontmatter,
  matematikrenderingens miljövariabler samt styrning av bakgrundsdemonen
  sidocd.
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
| `original/` | Markdown-källfiler (`.md`) samt valfria per-fil sidecar-konfigurationer (`.yaml`, `.pdf.yaml`, `.epub.yaml`). |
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
| `documentclass` | `article` | LaTeX-dokumentklass för PDF (`article`, `report`, `book`, `scrartcl` m.fl.). |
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
epub-chapter-level: 2
css:
  - config/epub.css
```

| Nyckel | Standardvärde | Beskrivning |
|--------|---------------|-------------|
| `to` | `epub3` | Utdataformatet EPUB 3. |
| `standalone` | `true` | Skapar ett komplett EPUB-paket med metadata och navigering. |
| `toc` | `true` | Skapar innehållsförteckning i EPUB-läsaren. |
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

### Recept 4: Justera matematikstorleken i EPUB

Öppna `config/math.env` och ändra `MATH_CSS_SCALE` (till exempel från `0.45`
till `0.40` för något mindre formler, eller `0.50` för större). Om `sidocd`
körs triggas en ny rendering automatiskt.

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
| `-h` | `--help` | | Visar hjälptext och avslutar. |

## Hur övervakning, debounce och jobbkön fungerar

- **Inledande genomsökning:** Vid start (om inte `--no-initial` angetts) går
  `sidocd` rekursivt igenom `original/` och köar varje `.md`-fil som saknar
  motsvarande `.epub` eller `.pdf`, eller där `.md`-filen har nyare
  modifieringstid (`mtime`) än någon av utdatafilerna.
- **Dynamiska underkataloger:** Skapar du nya underkataloger i `original/`
  medan demonen körs läggs nya `inotify`-bevakningar till automatiskt.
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

# Testning och felsökning

## Köra testsviten

```bash
make test
```

Testsviten i `tests/run_tests.sh` verifierar fyra delar:

1. Enhetstester för `src/mathml2tex.py`.
2. Direkt rendering av `original/example.md` till både EPUB (inklusive kontroll
   av inbäddade PNG-bilder, metadata och att inga råa `<math>`-taggar finns
   kvar) och PDF (`%PDF-`-huvud).
3. Sidecar-konfiguration och språkbyte (`lang: en`).
4. Fullständigt end-to-end-test av C11-demonen `bin/sidocd -d` med automatisk
   filskapning, rendering och ren nedstängning via `SIGTERM`.

## Vanliga felsökningssteg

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
- **Matematik-PNG ser konstig ut eller gammal cache misstänks:** Kör
  `rm -rf .cache/math` (eller `make clean && make`) och rendera om filen.
