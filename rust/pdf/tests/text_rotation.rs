#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(content: &str, page_extra: &str) -> String {
    let widths = "700 ".repeat(224);
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>{page_extra}>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding\
         /FirstChar 32/Widths[{widths}]>>endobj\n",
        content.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

#[test]
fn horizontal_text_keeps_its_words_and_lines() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td (one two) Tj 0 -14 Td (three) Tj ET", ""), "one two\nthree");
}

#[test]
fn text_turned_a_quarter_keeps_its_words_and_lines() {
    let turned = "BT /F 12 Tf 0 1 -1 0 100 20 Tm (one two) Tj 0 1 -1 0 85 20 Tm (three) Tj ET";
    assert_eq!(text(turned, ""), "one two\nthree");
    let cm = "q 0 1 -1 0 100 20 cm BT /F 12 Tf 0 0 Td (one two) Tj ET Q";
    assert_eq!(text(cm, ""), "one two");
}

#[test]
fn text_upside_down_and_on_a_turned_page_keeps_its_words() {
    assert_eq!(text("BT /F 12 Tf -1 0 0 -1 200 100 Tm (one two) Tj ET", ""), "one two");
    for turns in [90, 180, 270] {
        assert_eq!(text("BT /F 12 Tf 20 200 Td (one two) Tj ET", &format!("/Rotate {turns}")), "one two", "{turns}");
    }
}

#[test]
fn condensed_text_still_gets_a_space_between_words() {
    let kerned = "BT /F 12 Tf 50 Tz 20 200 Td [(on) -20 (e) -400 (two)] TJ ET";
    assert_eq!(text(kerned, ""), "one two");
}
