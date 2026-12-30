# Ändringslogg – `sidoc`

Alla väsentliga ändringar i projektet dokumenteras i denna fil.
Formatet bygger på [Keep a Changelog](https://keepachangelog.com/sv/1.1.0/) och projektet följer [Semantisk versionshantering](https://semver.org/lang/sv/).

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
