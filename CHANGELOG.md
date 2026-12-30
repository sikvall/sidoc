# Ändringslogg – `sidoc`

Alla väsentliga ändringar i projektet dokumenteras i denna fil.
Formatet bygger på [Keep a Changelog](https://keepachangelog.com/sv/1.1.0/) och projektet följer [Semantisk versionshantering](https://semver.org/lang/sv/).

## [0.2.1] - 2026-12-30

Buggfixar i bakgrundsdemonen, bokparsern, byggsystemet och MathML-konverteraren, nya funktioner för felloggar (`.err`), valbara format (`formats:`) och diagramstöd (Graphviz/Mermaid/PlantUML) samt genomgångna och kompletterade manualer.

### Tillagt

- **Felloggar i `rendered/` (`<namn>.err` i `src/render.sh`):** Vid byggfel från Pandoc, XeLaTeX, diagramfilter eller saknade bokkapitel skrivs felmeddelandena till `rendered/<namn>.err`. När renderingen sedan lyckas tas `.err`-filen bort automatiskt.
- **Valbara utdataformat (`formats:` i `src/render.sh`, `src/sidocd.c`):** Styr om ett dokument eller en bok ska renderas till `[epub]`, `[pdf]` eller `[epub, pdf]` via YAML-frontmatter, sidecar/`book.yaml` eller globalt i `config/metadata.yaml`. Respekteras även vid `sidocd`:s uppstartsskanning.
- **Diagramstöd (`src/diagram_to_img.lua`, `src/render_diagram.py`, `config/epub.css`):** Renderar diagramkodblock (`dot`/`graphviz`/`neato`/`fdp`/`circo`/`twopi`, `mermaid` via `mmdc` samt `plantuml`) med SHA-256-cache i `.cache/diagrams/` – vektor-PDF för PDF och 300 DPI PNG för EPUB, med stöd för `caption`, `width` och `height`.
- **Länkhantering mellan Markdown-filer (`src/md_links.lua`, `src/render.sh`):** Automatisk omskrivning av lokala `.md`-länkar i både flerkapitelsböcker och fristående dokument. Interna boklänkar (inklusive från underkataloger) blir klickbara `#ankare`-hopp i både PDF och EPUB; korsdokumentlänkar skrivs om till relativa `.pdf`-länkar i PDF (med stöd för `book.yaml` och `output:`) och avlindas till ren text i EPUB. Styrs via metadatanyckeln `md-links: auto | unwrap | keep`, varnar vid trasiga lokala länkar och lämnar externa URL:er orörda.

### Åtgärdat

- **Inledande genomsökning för sidecars, bilder och `config/` (`src/sidocd.c`):** Vid uppstart jämför `scan_md_recursive` nu även modifieringstider (`mtime`) för sidecar-filer (`<fil>.yaml`, `<fil>.pdf.yaml`, `<fil>.epub.yaml`), bokbilder (`.png`, `.jpg`, `.jpeg`, `.svg`) samt globala filer i `config/` mot genererade utdatafiler.
- **Borttagning av kapitelfiler i bokmappar (`src/watcher.h`, `src/watcher.c`, `src/sidocd.c`):** `inotify` bevakar nu även `IN_DELETE` och `IN_MOVED_FROM` så att borttagna kapitelfiler i en bokmapp automatiskt triggar omrendering av boken.
- **Robustare `book.yaml`-parsning (`src/render.sh`, `src/sidocd.c`):** Stöd för inline-listor (`chapters: [a.md, b.md]`), korrekt kommentarhantering med citattecken samt automatisk borttagning av eventuell `.epub`/`.pdf`-ändelse i `output:`.
- **Kompletterad MathML-pilmappning (`src/mathml2tex.py`):** Lade till Unicode-mappning för `\Leftarrow`, `\uparrow`, `\downarrow` och `\hookleftarrow`.
- **Header- och versionsberoenden i `Makefile`:** `src/sidocd.o`, `src/watcher.o` och `src/queue.o` har nu explicita beroenden på `.h`-filer och `VERSION` så att `make` alltid kompilerar om vid versions- eller headerändringar.

### Dokumentation & tester

- **Kompletterade manualer (`original/manual-se.md`, `original/manual-en.md`):**
  - Nytt eget kapitel om **Diagramstöd (Graphviz, Mermaid och PlantUML)** med live-renderat Graphviz-exempel, installationsanvisningar för `mmdc` samt jämförelsetabell.
  - Dokumentation för valbara format (`formats:` i YAML-referens + recept), felloggar (`rendered/<namn>.err`) samt Markdown-länkhantering (`md-links:` i YAML-referens + avsnittet om `.md`-länkar).
  - Uppdaterad sammanfattning (`abstract`), katalogöversikt med `original/example-book/`, `-v/--version`-flaggan i snabbstart och flaggtabell, bildsökvägar (`--resource-path`), YAML som kolon-användning samt felsökning för flerkapitelsböcker.
- **Exempeldokument (`original/example.md`):** Lade till avsnittet **Diagramexempel (Graphviz)** samt utkommenterat `formats: [pdf]`-exempel i frontmatter.
- **Utökad testsvit (`tests/run_tests.sh`):** Nya automatiserade tester för `formats: [pdf]`, skapande och automatisk borttagning av `.err`-felloggar, Graphviz `dot`-diagram samt intra-bok- och korsdokumentlänkar i `.md` (inklusive `md-links: unwrap`, trasiga länkar och externa URL:er; totalt 20 tester).

## [0.2.0] - 2026-12-30

Stöd för flerkapitelsböcker (`book.yaml`), förbättrad EPUB-typografi (titelsida, kapitelnumrering och TOC) samt kraftigt utökade användarmanualer.

### Tillagt

- **Flerkapitelsböcker med `book.yaml` (`src/render.sh`, `src/sidocd.c`, `src/watcher.c`, `src/watcher.h`):**
  - En underkatalog i `original/` som innehåller `book.yaml` behandlas som **ett** sammanslaget dokument (i stället för att rendera varje `.md`-fil separat) och byggs till `rendered/<bok>.epub` och `rendered/<bok>.pdf`.
  - Stöd för explicit kapitelordning via `chapters:` (inklusive kapitel i nästlade undermappar) eller automatisk rekursiv insamling i alfabetisk ordning, samt valfritt utdatanamn via `output:`.
  - Stöd för bokspecifika sidecar-filer (`book.pdf.yaml`, `book.epub.yaml`) samt fulla korsreferenser mellan kapitel.
  - Rekursiv realtidsövervakning i `bin/sidocd` för bokmappar och deras underkataloger (inklusive nyskapade undermappar, kapitel-`.md`, `book*.yaml`, `.css`, `.tex` och bilder).
- **Exempelbok (`original/example-book/`):** Komplett flerkapitelsbok med `book.yaml`, `book.epub.yaml` och kapitel både i bokmappen och i underkatalogen `chapters/`.
- **LaTeX-inspirerad rubrik- och titelsida för EPUB (`config/epub.yaml`, `config/epub.css`):** Explicit `epub-title-page: true` samt centrerad bok-/rapportstyling för `section.titlepage` (`h1.title`, `p.subtitle`, `p.author`, `p.publisher`, `p.date`, `div.rights` och `div.abstract`).
- **Utökade manualer (`original/manual-se.md`, `original/manual-en.md`):**
  - Fullständig referens över alla YAML-inställningar (inline frontmatter, sidecar-filer och globala `config/`-filer), inklusive recept för en- och tvåkolumnslayout (`classoption: [twocolumn]` / `[onecolumn]`).
  - Nytt kapitel om **Flerkapitelsböcker (`book.yaml`)** med YAML-förteckning och steg-för-steg-guide.
  - Nytt kapitel om **Markdown-syntax och inline-LaTeX** (textformatering, indentering, hur `:` används, listor, tabelljustering, PDF-kommandon som `\appendix` och `\newpage`, samt inline-symboler och pilar via `$...$`).
- **Utökad testsvit (`tests/run_tests.sh`):** Tester för direktrendering av `original/example-book/book.yaml` samt end-to-end-test av realtidsövervakning i nästlade bokunderkataloger med `bin/sidocd`.

### Åtgärdat

- **Kapitelnumrering och TOC i EPUB (`config/epub.yaml`, `config/epub.css`):** Lade till `number-sections: true` i `config/epub.yaml` samt `list-style-type: none` för `nav#toc ol, ol.toc` i `config/epub.css`, vilket åtgärdar saknade kapitelnummer och dubbla/felaktiga `1.`-markörer i EPUB-läsares innehållsförteckning.

## [0.1.0] - 2026-12-30

Första fungerande versionen av `sidoc` – ett lokalt, automatiserat dokumentations- och publiceringssystem från Markdown (`original/`) till EPUB och PDF (`rendered/`) med realtidsövervakning i C11 samt stöd för både TeX-matematik och MathML.

### Tillagt

#### C11-bakgrundsdemon (`bin/sidocd`)
- **Rekursiv `inotify`-övervakning (`src/watcher.h`, `src/watcher.c`):** Övervakar `original/` (inklusive automatisk bevakning av nyskapade underkataloger) och `config/`. Filtrerar fram `.md`-filer och sidecar-konfigurationer (`<fil>.yaml`, `<fil>.pdf.yaml`, `<fil>.epub.yaml`) samt ignorerar redigerarnas temporärfiler.
- **Debounce-kö och jobbhantering (`src/queue.h`, `src/queue.c`):** Per-fil-tillstånd (`PENDING`, `RUNNING`, `DIRTY`), 300 ms debounce med `CLOCK_MONOTONIC`, coalescing av täta sparningar och begränsat antal samtidiga jobb (`-j N`, standard `2`).
- **Demon- och CLI-stöd (`src/sidocd.c`):** Stöd för `-i/--input`, `-o/--output`, `-c/--config`, `-r/--renderer`, `-d/--daemon` (Unix-demon med PID- och loggfil), `-p/--pidfile`, `-l/--logfile`, `-j/--jobs`, `--debounce`, `--no-initial`, `-v/--version` och `-h/--help`. Self-pipe-signalhantering för `SIGINT`, `SIGTERM` och `SIGCHLD` i `poll()`-baserad huvudloop.

#### Matematikrendering (TeX & MathML)
- **Presentation MathML → LaTeX (`src/mathml2tex.py`):** Konverterare baserad på `lxml.etree` med stöd för grundelement (`<mi>`, `<mn>`, `<mo>`, `<mtext>`, `<mspace>`, `<mrow>`, `<mstyle>`, `<mpadded>`, `<semantics>`), bråk och rötter (`<mfrac>`, `<msqrt>`, `<mroot>`), index/exponenter (`<msup>`, `<msub>`, `<msubsup>`, `<mmultiscripts>`), över-/undertecken (`<mover>`, `<munder>`, `<munderover>`), matriser/parenteser (`<mtable>`, `<mtr>`, `<mtd>`, `<mfenced>`) samt Unicode-till-LaTeX-mappning.
- **TeX/MathML → transparent PNG (`src/render_math.py`):** Kompilerar formler via `latex` + `dvipng` (300 DPI transparent PNG med baslinjedjup via `--depth`) och cachar resultat med SHA-256 i `.cache/math/`.

#### Pandoc-filter & Render-pipeline
- **EPUB-filter (`src/math_to_img.lua`):** Konverterar både TeX-matematik och rå `<math>`-MathML till inbäddade PNG-bilder med alt-text och baslinjejustering för inline-formler.
- **PDF-filter (`src/mathml_to_tex.lua`):** Konverterar rå `<math>`-MathML till riktiga Pandoc `Math`-noder för skarp vektormatematik via `xelatex`.
- **Render-verktyg (`src/render.sh`, `bin/sidoc-render`):** Bevarar underkatalogstrukturen 1-till-1 från `original/` till `rendered/`, laddar globala och filspecifika konfigurationer, renderar till temporär katalog och flyttar atomiskt till `rendered/`. Stöder `-v/--version`.

#### Konfiguration, typografi & språkstöd (`config/`)
- **Trenivåkonfiguration:** Global standard i `config/`, valfria sidecar-filer i `original/` (`<fil>.yaml`, `<fil>.pdf.yaml`, `<fil>.epub.yaml`) och YAML-frontmatter i respektive `.md`-fil.
- **PDF- och LaTeX-konfiguration (`config/pdf.yaml`, `config/header.tex`, `config/metadata.yaml`):** `xelatex`, A4, 10pt, 1.05 radavstånd, Palatino (`TeX Gyre Pagella` & `TeX Gyre Pagella Math`), `Inter`, `Fira Code`, innehållsförteckning, sektionsnumrering samt språkstöd (`lang: sv`, `en`, m.fl.).
- **EPUB- och matematikkonfiguration (`config/epub.yaml`, `config/epub.css`, `config/math.env`):** Palatino-typsnittsstack, `.math-inline`/`.math-display` och `MATH_DPI=300` / `MATH_TEX_FONT=mathpazo`.

#### Byggsystem, dokumentation & tester
- **Byggsystem (`Makefile`, `VERSION`):** Kompilerar `bin/sidocd` med `-std=c11 -O2 -Wall -Wextra -Wpedantic -Werror`, installerar `bin/sidoc-render` och hanterar projektversion `0.1.0`.
- **Exempel och dokumentation (`original/example.md`, `original/manual-se.md`, `original/manual-en.md`, `README.md`):** Komplett exempeldokument med YAML-frontmatter, TeX-matematik och MathML samt användarmanualer.
- **Automatiserad testsvit (`tests/run_tests.sh`, `make test`):** Enhetstester för `mathml2tex.py`, direktrendering och verifiering av EPUB/PDF, test av per-fil sidecar-konfiguration och språkbyte (`lang: en`) samt end-to-end-test av bakgrundsdemonen `bin/sidocd -d`.
- **Manuell verifiering:** Visuellt kontrollerat att `rendered/example.epub` och `rendered/example.pdf` renderar TeX-matematik och MathML skarpt och rätt justerat, samt verifierat automatisk realtidsrendering med `./bin/sidocd` vid redigering av `original/example.md`.
