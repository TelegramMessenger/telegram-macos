#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(font: &str, content: &str) -> String {
    let map = "1 begincodespacerange <00> <FF> endcodespacerange \
               3 beginbfchar <41> <0048> <42> <0069> <20> <0020> endbfchar";
    let shape = "1000 0 d0 0 0 1000 1000 re f";
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<<{font}/ToUnicode 6 0 R>>endobj\n\
         6 0 obj<</Length {}>>stream\n{map}\nendstream endobj\n\
         7 0 obj<</Length {}>>stream\n{shape}\nendstream endobj\n",
        content.len(),
        map.len(),
        shape.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

const SKIA: &str = "/Type/Font/Subtype/Type3/FontBBox[0 0 1000 1000]/FontMatrix[0.001 0 0 0.001 0 0]\
    /CharProcs<</a 7 0 R>>/Encoding<</Type/Encoding/Differences[32/a 65/a/a]>>\
    /FirstChar 32/LastChar 66/Widths[600 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 600 600]\
    /Resources<<>>";

#[test]
fn type3_glyphs_of_chrome_and_cairo_stay_on_one_line() {
    assert_eq!(text(SKIA, "BT /F 12 Tf 20 200 Td (AB AB) Tj ET"), "Hi Hi");
    assert_eq!(text(SKIA, "BT /F 12 Tf 20 200 Td [(A) -30 (B) -600 (AB)] TJ ET"), "Hi Hi");
}

#[test]
fn type3_lines_still_break_where_the_text_moves_down() {
    assert_eq!(text(SKIA, "BT /F 12 Tf 20 200 Td (AB) Tj 0 -14 Td (AB) Tj ET"), "Hi\nHi");
}

#[test]
fn type3_fonts_drawn_at_one_unit_per_em_keep_working() {
    let unit = SKIA.replace("[0.001 0 0 0.001 0 0]", "[1 0 0 1 0 0]").replace("600", "0.6");
    assert_eq!(text(&unit, "BT /F 12 Tf 20 200 Td (AB AB) Tj ET"), "Hi Hi");
}
