use std::cell::Cell;
use telegram_pdf::{Dict, Document, Unpack, budget::Budget};

struct Counted(Cell<usize>);

impl Unpack for Counted {
    fn unpack(&self, _: &str, _: &[u8], _: &Dict<'_>, _: usize, _: &mut Budget<'_>) -> Option<Vec<u8>> {
        self.0.set(self.0.get() + 1);
        None
    }
}

fn page(font: &str) -> Vec<u8> {
    let content = "BT /F 12 Tf 20 20 Td <00410042> Tj ET";
    let map = "1 beginbfrange <0000> <00ff> <0000> endbfrange";
    format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 100 100]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<<{font}>>endobj\n\
         6 0 obj<</Length 4/Filter/FlateDecode>>stream\nfont\nendstream endobj\n\
         7 0 obj<</Length {}>>stream\n{map}\nendstream endobj\n",
        content.len(),
        map.len(),
    )
    .into_bytes()
}

fn read(font: &str) -> (String, usize, usize) {
    let bytes = page(font);
    let unpack = Counted(Cell::new(0));
    let mut document = Document::with_options(&bytes, &|| false, &unpack, &()).expect("document");
    let text = document.text(0).expect("text");
    let for_text = unpack.0.get();
    document.pixels(0, 10, 10).expect("pixels");
    (text, for_text, unpack.0.get() - for_text)
}

#[test]
fn text_leaves_a_font_file_it_does_not_need_packed() {
    let composite = "/Subtype/Type0/Encoding/Identity-H/ToUnicode 7 0 R\
        /DescendantFonts[<</FontDescriptor<</FontFile2 6 0 R>>>>]";
    assert_eq!(read(composite), ("AB".into(), 0, 1));
    let simple = "/Subtype/TrueType/Encoding/WinAnsiEncoding/FirstChar 0/Widths[500]\
        /FontDescriptor<</FontFile2 6 0 R>>";
    let (text, for_text, for_pixels) = read(simple);
    assert_eq!((text.as_str(), for_text, for_pixels), ("A B", 0, 1));
}

#[test]
fn text_still_unpacks_a_font_file_that_decides_it() {
    for simple in [
        "/Subtype/TrueType/Encoding/WinAnsiEncoding",
        "/Subtype/TrueType/FirstChar 0/Widths[500]",
        "/Subtype/TrueType/Encoding/WinAnsiEncoding/FirstChar 0/Widths[500]/BaseFont/Symbol",
    ] {
        assert_eq!(read(&format!("{simple}/FontDescriptor<</FontFile2 6 0 R>>")).1, 1, "{simple}");
    }
}
