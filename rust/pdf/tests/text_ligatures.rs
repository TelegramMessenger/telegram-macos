#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(font: &str, content: &str, objects: &str) -> String {
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<<{font}>>endobj\n{objects}",
        content.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

#[test]
fn ligature_glyphs_of_a_type1_font_are_spelled_out() {
    let font = "/Type/Font/Subtype/Type1/BaseFont/Foo/Encoding<</Type/Encoding/Differences[65/ff/fi/fl/ffi/ffl]>>\
                /FirstChar 65/LastChar 69/Widths[600 600 600 600 600]";
    assert_eq!(text(font, "BT /F 12 Tf 20 200 Td (ABCDE) Tj ET", ""), "fffiflffiffl");
}

#[test]
fn ligatures_mapped_by_a_map_to_unicode_are_spelled_out() {
    let map = "1 beginbfrange <01> <07> <FB00> endbfrange";
    let objects = format!("6 0 obj<</Length {}>>stream\n{map}\nendstream endobj\n", map.len());
    let font = "/Type/Font/Subtype/Type1/BaseFont/Foo/ToUnicode 6 0 R/FirstChar 1/Widths[600 600 600 600 600 600 600]";
    assert_eq!(text(font, "BT /F 12 Tf 20 200 Td <01020304050607> Tj ET", &objects), "fffiflffifflstst");
}
