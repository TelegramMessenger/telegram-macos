use crate::Host;
use crate::numbers::{hex, list, whole};
use crate::typeface::Typeface;

const START: &[u8] = b"%PDF-1.7\n%\xE2\xE3\xCF\xD3\n";
const FIRST: usize = 3;

#[derive(Default)]
pub struct File {
    bytes: Vec<u8>,
    places: Vec<usize>,
}

impl File {
    pub fn next(&self) -> usize {
        FIRST + self.places.len()
    }

    pub fn object(&mut self, body: &str) {
        let number = self.next();
        self.places.push(self.bytes.len());
        self.bytes.extend_from_slice(object(number, body).as_bytes());
    }

    pub fn stream(&mut self, entries: &str, compressed: &[u8]) {
        let (number, length) = (self.next(), compressed.len());
        self.places.push(self.bytes.len());
        let start = format!("{number} 0 obj\n<< /Length {length} /Filter /FlateDecode{entries} >>\nstream\n");
        self.bytes.extend_from_slice(start.as_bytes());
        self.bytes.extend_from_slice(compressed);
        self.bytes.extend_from_slice(b"\nendstream\nendobj\n");
    }

    pub fn typeface<'a>(&mut self, typeface: &Typeface<'a>, host: &mut impl Host<'a>) -> Option<()> {
        let program = typeface.program(host)?;
        let first = self.next();
        let codes = &typeface.codes;
        let hash =
            codes.iter().fold(2_166_136_261u32, |hash, code| (hash ^ u32::from(code.glyph)).wrapping_mul(16_777_619));
        let tag: String = (0..6).map(|place| char::from(b'A' + ((hash >> (place * 5)) % 26) as u8)).collect();
        let name = format!("/{tag}+{}", typeface.name);
        let widths = listed(codes.iter().map(|code| typeface.font.advance(code.glyph) * 1000.0));
        let descendant = first + 1;
        self.object(&format!(
            "<< /Type /Font /Subtype /Type0 /BaseFont {name} /Encoding /Identity-H \
             /DescendantFonts [{descendant} 0 R] /ToUnicode {} 0 R >>",
            first + 5
        ));
        self.object(&format!(
            "<< /Type /Font /Subtype /CIDFontType2 /BaseFont {name} \
             /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> \
             /FontDescriptor {} 0 R /W [0 [{widths}]] /CIDToGIDMap {} 0 R >>",
            first + 2,
            first + 4
        ));
        self.object(&format!(
            "<< /Type /FontDescriptor /FontName {name} /Flags {} /FontBBox [{}] /ItalicAngle {} /Ascent {} \
             /Descent {} /CapHeight {} /StemV 80 /FontFile2 {} 0 R >>",
            if typeface.italic_angle == 0.0 { 32 } else { 96 },
            listed(typeface.bounds),
            listed([typeface.italic_angle]),
            listed([typeface.ascent * 1000.0]),
            listed([-typeface.descent * 1000.0]),
            listed([typeface.cap_height * 1000.0]),
            first + 3
        ));
        self.stream(&format!(" /Length1 {}", program.len()), &host.compressed(&program)?);
        let glyphs: Vec<u8> = codes.iter().flat_map(|code| code.glyph.to_be_bytes()).collect();
        self.stream("", &host.compressed(&glyphs)?);
        self.stream("", &host.compressed(&unicode_map(typeface))?);
        Some(())
    }

    pub fn finish(mut self, pages: usize, size: [f64; 2], fonts: &str) -> Vec<u8> {
        let kids: Vec<String> = (0..pages).map(|page| format!("{} 0 R", FIRST + page * 2)).collect();
        let [catalog, tree] = [
            object(1, "<< /Type /Catalog /Pages 2 0 R >>"),
            object(
                2,
                &format!(
                    "<< /Type /Pages /Kids [{}] /Count {pages} /MediaBox [0 0 {}] /Resources << /Font << {fonts} >> >> >>",
                    kids.join(" "),
                    listed(size)
                ),
            ),
        ];
        let start = [START, catalog.as_bytes(), tree.as_bytes()].concat();
        let (table, count) = (start.len() + self.bytes.len(), self.next());
        let mut lines = format!("xref\n0 {count}\n0000000000 65535 f \n");
        let first = [START.len(), START.len() + catalog.len()];
        for place in first.into_iter().chain(self.places.iter().map(|place| start.len() + place)) {
            lines.push_str(&format!("{place:010} 00000 n \n"));
        }
        lines.push_str(&format!("trailer\n<< /Size {count} /Root 1 0 R >>\nstartxref\n{table}\n%%EOF\n"));
        self.bytes.reserve_exact(start.len() + lines.len());
        self.bytes.splice(..0, start);
        self.bytes.extend_from_slice(lines.as_bytes());
        self.bytes
    }
}

fn object(number: usize, body: &str) -> String {
    format!("{number} 0 obj\n{body}\nendobj\n")
}

fn listed(values: impl IntoIterator<Item = f64>) -> String {
    let mut output = Vec::new();
    list(values, &mut output);
    String::from_utf8(output).expect("ASCII numbers")
}

fn unicode_map(typeface: &Typeface) -> Vec<u8> {
    let count = typeface.codes.len().saturating_sub(1);
    let mut map = Vec::with_capacity(280 + count * 16);
    map.extend_from_slice(
        b"/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n\
        /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n\
        /CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n\
        1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n",
    );
    let mut code_index = 1usize;
    for block in typeface.codes.get(1..).unwrap_or(&[]).chunks(100) {
        whole(block.len(), &mut map);
        map.extend_from_slice(b" beginbfchar\n");
        for entry in block {
            map.push(b'<');
            map.extend_from_slice(&hex(code_index as u16));
            code_index += 1;
            map.extend_from_slice(b"> <");
            map.extend(typeface.text_of(entry).encode_utf16().take(64).flat_map(hex));
            map.extend_from_slice(b">\n");
        }
        map.extend_from_slice(b"endbfchar\n");
    }
    map.extend_from_slice(b"endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend\n");
    map
}
