# Fixture books

The tiny book files in this directory are generated once and committed. They are
copied into the fixture server's library by `../fixture-server.sh` and opened by
the reader tests. To regenerate them, run the block below from this
directory (`scripts/fixtures`). It needs `ffmpeg`, `zip`, `iconv` and
`python3`, all present on a developer Mac with Homebrew ffmpeg.

```sh
set -euo pipefail
work=$(mktemp -d)

# cover.jpg: a 300x450 test pattern (poster ratio 2:3)
ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc2=size=300x450:duration=1" -frames:v 1 -q:v 6 cover.jpg

# tiny.epub: EPUB 3 with two chapters and a nav; mimetype stored first, uncompressed
mkdir -p "$work/epub/META-INF" "$work/epub/OEBPS"
printf 'application/epub+zip' > "$work/epub/mimetype"
cat > "$work/epub/META-INF/container.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>
EOF
cat > "$work/epub/OEBPS/content.opf" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid" xml:lang="ru">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="uid">urn:uuid:7c1f6a52-6c43-4c1a-9a55-0f0f3b0e7a01</dc:identifier>
    <dc:title>Крошечная книга</dc:title>
    <dc:creator>Фикстурный Автор</dc:creator>
    <dc:language>ru</dc:language>
    <meta property="dcterms:modified">2026-10-25T00:00:00Z</meta>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>
EOF
cat > "$work/epub/OEBPS/nav.xhtml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="ru">
<head><title>Оглавление</title></head>
<body><nav epub:type="toc"><ol>
  <li><a href="ch1.xhtml">Глава первая</a></li>
  <li><a href="ch2.xhtml">Глава вторая</a></li>
</ol></nav></body></html>
EOF
for n in 1 2; do
  title=$([ "$n" = 1 ] && echo 'Глава первая' || echo 'Глава вторая')
  cat > "$work/epub/OEBPS/ch$n.xhtml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="ru">
<head><title>$title</title></head>
<body><h1>$title</h1>
<p>Это крошечная книга для тестов приложения Vault. Абзац один.</p>
<p>Второй абзац главы, чтобы было что листать.</p>
</body></html>
EOF
done
rm -f tiny.epub
(cd "$work/epub" && zip -X -0 -q "$OLDPWD/tiny.epub" mimetype && zip -X -9 -r -q "$OLDPWD/tiny.epub" META-INF OEBPS)

# tiny-cp1251.fb2: FictionBook 2 in Windows-1251 with the encoding NOT declared
# (the app must re-encode it, like web/src/reader/fb2text.ts)
cat > "$work/tiny.fb2" <<'EOF'
<?xml version="1.0"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">
<description><title-info>
  <genre>prose</genre>
  <author><first-name>Фикстурный</first-name><last-name>Автор</last-name></author>
  <book-title>Крошечная книга FB2</book-title>
  <lang>ru</lang>
</title-info></description>
<body>
<section><title><p>Глава первая</p></title><p>Текст в кодировке Windows-1251.</p></section>
<section><title><p>Глава вторая</p></title><p>Ещё немного текста.</p></section>
</body>
</FictionBook>
EOF
iconv -f UTF-8 -t CP1251 "$work/tiny.fb2" > tiny-cp1251.fb2

# tiny.pdf: three pages, hand-written PDF 1.4 with a correct xref table
python3 -I - <<'EOF'
pages = 3
objs = ["<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [%s] /Count %d >>" % (" ".join("%d 0 R" % (4 + 2 * i) for i in range(pages)), pages),
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
for i in range(pages):
    text = "BT /F1 36 Tf 72 700 Td (Page %d) Tj ET" % (i + 1)
    objs.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents %d 0 R /Resources << /Font << /F1 3 0 R >> >> >>" % (5 + 2 * i))
    objs.append("<< /Length %d >>\nstream\n%s\nendstream" % (len(text), text))
out = b"%PDF-1.4\n"
offsets = []
for n, body in enumerate(objs, 1):
    offsets.append(len(out))
    out += ("%d 0 obj\n%s\nendobj\n" % (n, body)).encode()
xref = len(out)
out += ("xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)).encode()
for off in offsets:
    out += ("%010d 00000 n \n" % off).encode()
out += ("trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)).encode()
open("tiny.pdf", "wb").write(out)
EOF

# tiny.cbz: three numbered JPEG pages and a ComicInfo.xml marking it as manga (rtl)
mkdir -p "$work/cbz"
for n in 1 2 3; do
  ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc2=size=400x600:duration=1" \
    -vf "drawbox=x=0:y=0:w=40*$n:h=40:color=red@1:t=fill" -frames:v 1 -q:v 8 "$work/cbz/00$n.jpg"
done
cat > "$work/cbz/ComicInfo.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<ComicInfo><Series>Фикстурная манга</Series><Volume>1</Volume><Manga>YesAndRightToLeft</Manga></ComicInfo>
EOF
rm -f tiny.cbz
(cd "$work/cbz" && zip -X -0 -q "$OLDPWD/tiny.cbz" 001.jpg 002.jpg 003.jpg ComicInfo.xml)

rm -rf "$work"
ls -l cover.jpg tiny.epub tiny-cp1251.fb2 tiny.pdf tiny.cbz
```

# StoreZip test zips

`VaultKit/Tests/VaultCoreTests/Fixtures/store3.zip` and `deflate1.zip` are
written by Go's `archive/zip`, the same writer as the server's
`/api/comics/{fileId}/pages.zip`. `store3.zip` has three `zip.Store` entries
`page-0001.jpg`…`page-0003.jpg`; `zip.Writer` sets flag `0x8` and writes the CRC
and sizes as 0 in the local headers (the real values sit in data descriptors and
the central directory). `deflate1.zip` has one `zip.Deflate` entry, which
`StoreZip` must refuse. Page `n` holds the line `page <n>\n` repeated `100*n`
times (StoreZipTests rebuilds the same bytes). To regenerate them, save the
program below as `main.go` in an empty scratch directory, run `go run main.go`
there and copy the two zips into the Fixtures directory.

```go
// Writes the StoreZip test fixtures: store3.zip (3 zip.Store entries, sizes in
// data descriptors, as the server's pages.zip) and deflate1.zip (1 zip.Deflate entry).
package main

import (
	"archive/zip"
	"bytes"
	"fmt"
	"os"
	"strings"
)

func page(n int) []byte { return []byte(strings.Repeat(fmt.Sprintf("page %d\n", n), 100*n)) }

func write(name string, method uint16, count int) {
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for n := 1; n <= count; n++ {
		w, err := zw.CreateHeader(&zip.FileHeader{Name: fmt.Sprintf("page-%04d.jpg", n), Method: method})
		if err != nil {
			panic(err)
		}
		if _, err := w.Write(page(n)); err != nil {
			panic(err)
		}
	}
	if err := zw.Close(); err != nil {
		panic(err)
	}
	if err := os.WriteFile(name, buf.Bytes(), 0o644); err != nil {
		panic(err)
	}
}

func main() {
	write("store3.zip", zip.Store, 3)
	write("deflate1.zip", zip.Deflate, 1)
}
```
