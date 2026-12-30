# Kapitelstruktur och underkataloger {#struktur}

I **Kapitel 2** visar vi hur tabeller, listor och namngivna fotnoter fungerar i
ett flerkapitelsdokument[^struktur-1].

| Fil | Roll | Renderas som |
|:----|:----:|-------------:|
| `book.yaml` | Manifest & metadata | Hela boken |
| `book.epub.yaml` | EPUB-defaults | `epub-chapter-level: 1` |
| `01-inledning.md` | Kapitel 1 | Ingår i boken |
| `chapters/03-bilaga.md` | Kapitel 3 (undermapp) | Ingår i boken |

: Översikt över filerna i `original/example-book/`.

När bakgrundsdemonen `bin/sidocd` körs bevakar den både huvudmappen
`original/example-book/` och alla dess underkataloger (såsom `chapters/`).
Sparar du någon fil inuti boken triggas automatiskt en samlad omrendering av
hela boken.

[^struktur-1]: Detta är en namngiven fotnot i Kapitel 2 (`02-kapitelstruktur.md`).
