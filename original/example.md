---
# === Grundläggande dokumentmetadata (används i både LaTeX/PDF och EPUB) ===
title: "Sidoc – Exempeldokument och konfigurationsguide"
subtitle: "Automatisk rendering från Markdown till EPUB och PDF med TeX och MathML"
author:
  - "Anders Sikvall"
date: "2026-12-30"
lang: sv
rights: "© 2026 Anders Sikvall"
keywords:
  - sidoc
  - pandoc
  - epub
  - pdf
  - mathml
  - latex
abstract: |
  Detta exempeldokument visar hur du strukturerar YAML-frontmatter i en
  Markdown-fil så att titel, författare, datum, språk och typografi hamnar
  rätt i både LaTeX/PDF och EPUB. Dokumentet innehåller även exempel på
  både TeX-matematik och MathML.

# === Valfria överskrivningar per dokument ===
# Global standard kommer från config/pdf.yaml och config/epub.yaml:
#   papersize: a4, fontsize: 10pt, linestretch: 1.05,
#   mainfont: "TeX Gyre Pagella" (Palatino), mathfont: "TeX Gyre Pagella Math"
#
# Avkommentera raderna nedan om du vill ändra något enbart för denna fil:
# lang: en                    # Byt språk till engelska (avstavning + rubriker)
# mainfont: "EB Garamond"     # Byt brödtexttypsnitt i PDF
# sansfont: "DejaVu Sans"     # Byt rubrik-/sans-typsnitt i PDF
# monofont: "DejaVu Sans Mono"
# fontsize: 11pt              # Byt textstorlek
# linestretch: 1.15           # Byt radavstånd
# geometry:
#   - margin=2cm              # Byt sidmarginaler
# documentclass: article      # Byt LaTeX-dokumentklass (t.ex. article, report, book)
# formats: [pdf]              # Rendera enbart PDF (eller [epub], standard: [epub, pdf])
# toc: false                  # Stäng av innehållsförteckning (i .pdf.yaml/.epub.yaml)
# number-sections: false      # Stäng av sektionsnumrering
---

# Introduktion

Välkommen till **sidoc**! När bakgrundsdemonen `bin/sidocd` körs bevakar den
katalogen `original/` i realtid. Så snart du sparar ändringar i den här filen
renderas både en ny **EPUB** och en ny **PDF** i katalogen `rendered/`.

Svenska tecken som å, ä, ö och Å, Ä, Ö fungerar direkt i både PDF (via XeLaTeX)
och EPUB 3.

# Konfiguration i tre nivåer

Systemet stödjer konfiguration i tre tydliga nivåer där en mer specifik nivå
alltid vinner över en mer generell:

1. **Global standard (`config/`):**
   - `config/pdf.yaml` styr PDF-renderingen (standard: Palatino via
     `TeX Gyre Pagella`, A4, `10pt`, radavstånd `1.05`, `xelatex`).
   - `config/header.tex` innehåller din anpassningsbara LaTeX-preamble.
   - `config/epub.yaml` och `config/epub.css` styr EPUB-utseendet.
   - `config/math.env` styr PNG-renderingen av matematik för EPUB.
2. **Sidecar-filer per dokument i `original/`:**
   - Lägg valfritt en `example.yaml` bredvid `example.md` för gemensamma
     metadata, eller `example.pdf.yaml` / `example.epub.yaml` för formatspecifika
     Pandoc-inställningar.
   - Ändringar i en sidecar-fil triggar automatisk omrendering av tillhörande
     `.md`-fil.
3. **YAML-frontmatter i själva `.md`-filen:**
   - Som i toppen av denna fil – perfekt för `title`, `author`, `date`, `lang`,
     `abstract` och eventuella typsnitts- eller layoutjusteringar.

## Språkval

Sätt `lang` i YAML-frontmatter till en BCP-47-språkkod, till exempel:

| Språk    | Kod     | Effekt i PDF (XeLaTeX) & EPUB |
|----------|---------|-------------------------------|
| Svenska  | `sv`    | Svensk avstavning, *Innehåll*, `xml:lang="sv"` |
| Engelska | `en`    | Engelsk avstavning, *Contents*, `xml:lang="en"` |
| Brittisk | `en-GB` | Brittisk avstavning och språktagg |
| Tyska    | `de`    | Tysk avstavning, *Inhaltsverzeichnis* |

# Matematikexempel

Alla formler nedan renderas till högupplösta transparenta PNG-bilder med
baslinjejustering i EPUB, och som skarp vektormatematik i PDF.

## TeX-matematik (inline och display)

Einsteins berömda samband $E = mc^2$ och Eulers identitet $e^{i\pi} + 1 = 0$
fungerar sömlöst mitt i löpande text, liksom bråk som $\frac{a + b}{c - d}$.

En centrerad display-ekvation (Gauss-integralen):

$$
\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}
$$

Och en summa med gränser samt matris:

$$
\sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6}, \qquad
A = \begin{pmatrix}
  \cos\theta & -\sin\theta \\
  \sin\theta & \cos\theta
\end{pmatrix}
$$

## MathML (inline och display)

Systemet hanterar även rå Presentation MathML direkt i Markdown-filen.
Här är ett inline-exempel:
<math xmlns="http://www.w3.org/1998/Math/MathML"><mrow><msup><mi>a</mi><mn>2</mn></msup><mo>+</mo><msup><mi>b</mi><mn>2</mn></msup><mo>=</mo><msup><mi>c</mi><mn>2</mn></msup></mrow></math>
som bäddas in på samma rad som texten.

Nedan visas andragradsformeln skriven i block-MathML:

<math xmlns="http://www.w3.org/1998/Math/MathML" display="block">
  <mrow>
    <mi>x</mi>
    <mo>=</mo>
    <mfrac>
      <mrow>
        <mo>-</mo>
        <mi>b</mi>
        <mo>&#x00B1;</mo>
        <msqrt>
          <mrow>
            <msup><mi>b</mi><mn>2</mn></msup>
            <mo>-</mo>
            <mn>4</mn><mi>a</mi><mi>c</mi>
          </mrow>
        </msqrt>
      </mrow>
      <mrow>
        <mn>2</mn><mi>a</mi>
      </mrow>
    </mfrac>
  </mrow>
</math>

# Diagramexempel (Graphviz)

`sidoc` renderar diagramkodblock automatiskt till vektor-PDF (i PDF) och
högupplöst PNG (i EPUB) via `src/diagram_to_img.lua` och `.cache/diagrams/`:

```{.dot caption="Översikt över byggflödet i sidoc" width="85%"}
digraph G {
  rankdir=LR;
  node [shape=box, style=rounded];
  "original/*.md" -> "sidoc-render";
  "sidoc-render" -> "rendered/*.epub";
  "sidoc-render" -> "rendered/*.pdf";
}
```

# Kodexempel

```c
#include <stdio.h>

int main(void) {
    printf("Hej från sidoc (C11)!\n");
    return 0;
}
```

