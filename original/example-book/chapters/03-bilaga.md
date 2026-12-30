# Bilaga i underkatalog {#bilaga}

Denna fil ligger i underkatalogen `original/example-book/chapters/03-bilaga.md`
och bekräftar att både `sidoc-render` och realtidsövervakningen i `sidocd`
stöder kapitel i nästlade undermappar.

Sammanfattning av flödet:

- Redigera en fil i bokmappen (eller en underkatalog) $\rightarrow$ `sidocd` upptäcker ändringen via `inotify`.
- Demonen hittar närmaste `book.yaml` uppåt i katalogträdet $\rightarrow$ schemalägger **ett** jobb för hela boken.
- `sidoc-render` sammanfogar alla kapitel i rätt ordning $\rightarrow$ atomisk uppdatering av `rendered/example-book.epub` och `rendered/example-book.pdf`.
