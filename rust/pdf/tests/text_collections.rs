#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(ordering: &str, content: &str) -> String {
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type0/BaseFont/Sample/Encoding/Identity-H\
         /DescendantFonts[<</Subtype/CIDFontType0/BaseFont/Sample/DW 500\
         /CIDSystemInfo<</Registry(Adobe)/Ordering({ordering})/Supplement 2>>>>]>>endobj\n",
        content.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

#[test]
fn latin_cids_of_the_adobe_collections_read_as_ascii() {
    // CID 41 is H, 70 is e, 77 is l, 80 is o, 1 is the space.
    for ordering in ["Japan1", "GB1", "CNS1", "Korea1"] {
        assert_eq!(text(ordering, "BT /F 12 Tf 20 200 Td <00290046004D004D0050> Tj ET"), "Hello", "{ordering}");
    }
}

#[test]
fn the_yen_sign_and_cids_outside_the_latin_range_are_kept_apart() {
    assert_eq!(text("Japan1", "BT /F 12 Tf 20 200 Td <003D> Tj ET"), "\u{a5}");
    assert_eq!(text("GB1", "BT /F 12 Tf 20 200 Td <003D> Tj ET"), "\\");
    assert_eq!(text("Japan1", "BT /F 12 Tf 20 200 Td <0100> Tj ET"), "");
    assert_eq!(text("Identity", "BT /F 12 Tf 20 200 Td <0029> Tj ET"), "");
}
