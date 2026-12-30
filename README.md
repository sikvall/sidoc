# sidoc

Automatiserat dokumentations- och publiceringssystem från Markdown (`original/`) till EPUB och PDF (`rendered/`) med realtidsövervakning i C11 och stöd för både TeX-matematik och MathML.

## Snabbstart

```bash
# Bygg C11-bakgrundsdemonen (bin/sidocd) och render-verktyget (bin/sidoc-render)
make

# Kör testsviten
make test

# Rendera en enskild fil manuellt
./bin/sidoc-render original/example.md

# Starta bakgrundsdemonen i förgrunden
./bin/sidocd

# Starta som äkta bakgrundsdemon med PID-fil och loggfil
./bin/sidocd -d -p /tmp/sidocd.pid -l /tmp/sidocd.log

# Stoppa bakgrundsdemonen
kill "$(cat /tmp/sidocd.pid)"
```

## Katalogstruktur

- `original/` – Markdown-källfiler (`.md`), valfria sidecar-konfigurationer (`<fil>.yaml`, `<fil>.pdf.yaml`, `<fil>.epub.yaml`) samt flerkapitelsböcker i underkataloger med `book.yaml`.
- `rendered/` – Genererade `.epub`- och `.pdf`-filer (1-till-1 med bevarad underkatalogstruktur, eller sammanslagna böcker från `book.yaml`).
- `config/` – Global konfiguration (`metadata.yaml`, `pdf.yaml`, `header.tex`, `epub.yaml`, `epub.css`, `math.env`). Standard: **Palatino** (`TeX Gyre Pagella` & `TeX Gyre Pagella Math`), **A4**, **10pt**, **1.05** radavstånd, språk `sv`.
- `src/` – Källkod för C11-demonen, Pandoc Lua-filter, MathML/TeX-renderare och render-skript.
- `bin/` – Kompilerade binärer (`sidocd`) och körbara verktyg (`sidoc-render`).
- `tests/` – Automatiserad testsvit (`make test`).

Se [original/example.md](original/example.md) för ett fristående dokument, [original/example-book/book.yaml](original/example-book/book.yaml) för en flerkapitelsbok samt [original/manual-se.md](original/manual-se.md) / [original/manual-en.md](original/manual-en.md) för fullständiga manualer.
