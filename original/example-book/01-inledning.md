# Inledning {#inledning}

Detta är **Kapitel 1** i exempelboken. Eftersom katalogen innehåller filen
`book.yaml` slår `sidoc` samman alla kapitel i angiven ordning till **en**
EPUB-fil (`rendered/example-book.epub`) och **en** PDF-fil
(`rendered/example-book.pdf`).

Fotnoter kan skrivas antingen inline (`^[kort fotnot]`) eller med ett
kapitelunikt namn så att fotnoter inte krockar mellan kapitelfiler[^inledning-1].

Du kan också korsreferera direkt mellan kapitel, till exempel till
[kapitlet om struktur](#struktur) eller [bilagan i underkatalogen](#bilaga).

En enkel inline-formel som fungerar i båda formaten: $E = mc^2$ ($\Rightarrow$
samma typografi i både PDF och EPUB).

[^inledning-1]: Detta är en namngiven fotnot i Kapitel 1 (`01-inledning.md`).
