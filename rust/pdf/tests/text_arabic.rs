#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(content: &str) -> String {
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type0/BaseFont/Arial/Encoding/UniJIS-UCS2-H\
         /DescendantFonts[<</Subtype/CIDFontType0/BaseFont/Arial/DW 1000\
         /CIDSystemInfo<</Registry(Adobe)/Ordering(Japan1)/Supplement 6>>>>]>>endobj\n",
        content.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

#[test]
fn arabic_presentation_forms_read_as_their_base_letters() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td <FE8DFEE3FEAE> Tj ET"), "\u{627}\u{645}\u{631}");
    assert_eq!(text("BT /F 12 Tf 20 200 Td <FEDFFE8EFEE3FE8E> Tj ET"), "\u{644}\u{627}\u{645}\u{627}");
    assert_eq!(
        text("BT /F 12 Tf 20 200 Td <FEFBFEF5FEF7FEF9> Tj ET"),
        "\u{644}\u{627}\u{644}\u{622}\u{644}\u{623}\u{644}\u{625}"
    );
}

#[test]
fn persian_and_point_forms_read_as_their_base_letters() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td <FB56FB7AFB92FBFCFB8A> Tj ET"), "\u{67e}\u{686}\u{6af}\u{6cc}\u{698}");
    assert_eq!(text("BT /F 12 Tf 20 200 Td <FE76FE7CFE70> Tj ET"), "\u{64e}\u{651}\u{64b}");
    assert_eq!(text("BT /F 12 Tf 20 200 Td <FDF2> Tj ET"), "\u{627}\u{644}\u{644}\u{647}");
}

#[test]
fn letters_outside_the_presentation_blocks_are_left_alone() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td <0627064500410031FF21> Tj ET"), "\u{627}\u{645}A1\u{ff21}");
}
