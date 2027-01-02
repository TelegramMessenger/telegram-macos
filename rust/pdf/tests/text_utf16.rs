#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(encoding: &str, content: &str) -> String {
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type0/BaseFont/HeiseiMin-W3/Encoding/{encoding}\
         /DescendantFonts[<</Subtype/CIDFontType0/BaseFont/HeiseiMin-W3/DW 1000\
         /CIDSystemInfo<</Registry(Adobe)/Ordering(Japan1)/Supplement 6>>>>]>>endobj\n",
        content.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

#[test]
fn utf16_cmaps_read_a_surrogate_pair_as_one_character() {
    for name in ["UniJIS-UTF16-H", "UniGB-UTF16-H", "UniCNS-UTF16-H", "UniKS-UTF16-H"] {
        assert_eq!(text(name, "BT /F 12 Tf 20 200 Td <0041D83DDE003042> Tj ET"), "A\u{1F600}\u{3042}", "{name}");
    }
}

#[test]
fn utf16_cmaps_keep_reading_two_byte_codes_after_a_lone_surrogate() {
    assert_eq!(text("UniJIS-UTF16-H", "BT /F 12 Tf 20 200 Td <0041D83D0042> Tj ET"), "A B");
    assert_eq!(text("UniJIS-UCS2-H", "BT /F 12 Tf 20 200 Td <00413042> Tj ET"), "A\u{3042}");
}
