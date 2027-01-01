#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(encoding: &str, content: &str) -> String {
    let widths = "500 ".repeat(224);
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica{encoding}/FirstChar 32/Widths[{widths}]>>endobj\n",
        content.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

#[test]
fn code_173_of_win_ansi_is_the_hyphen_the_specification_gives_it() {
    let shown = text("/Encoding/WinAnsiEncoding", "BT /F 12 Tf 20 200 Td (co\\255operate) Tj ET");
    assert_eq!(shown, "co-operate");
}

#[test]
fn the_neighbouring_codes_and_other_encodings_are_unchanged() {
    assert_eq!(text("/Encoding/WinAnsiEncoding", "BT /F 12 Tf 20 200 Td (\\254\\256\\240) Tj ET"), "\u{ac}\u{ae}\u{a0}");
    assert_eq!(text("/Encoding/MacRomanEncoding", "BT /F 12 Tf 20 200 Td (\\255) Tj ET"), "\u{2260}");
}
