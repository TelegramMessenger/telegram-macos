#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(content: &str) -> String {
    let widths = "700 ".repeat(224);
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>/Properties<</P1<</ActualText(pro)>>>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding\
         /FirstChar 32/Widths[{widths}]>>endobj\n",
        content.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

#[test]
fn marked_content_with_actual_text_replaces_its_glyphs() {
    let utf16 = "BT /F 12 Tf 20 200 Td (ef) Tj /Span <</ActualText<FEFF00660069>>> BDC (AB) Tj EMC (cient) Tj ET";
    assert_eq!(text(utf16), "efficient");
    let plain = "BT /F 12 Tf 20 200 Td (ef) Tj /Span <</ActualText(fi)>> BDC (A) Tj (B) Tj EMC (cient) Tj ET";
    assert_eq!(text(plain), "efficient");
}

#[test]
fn actual_text_may_come_from_the_properties_and_may_be_empty() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td /Span /P1 BDC (XYZ) Tj EMC ET"), "pro");
    assert_eq!(text("BT /F 12 Tf 20 200 Td (a) Tj /Span <</ActualText()>> BDC (XYZ) Tj EMC (b) Tj ET"), "ab");
}

#[test]
fn actual_text_covers_nested_marked_content_and_ends_with_its_own_end() {
    let nested = "BT /F 12 Tf 20 200 Td /Span <</ActualText(one)>> BDC /Span <</MCID 0>> BDC (AB) Tj EMC (CD) Tj EMC ( two) Tj ET";
    assert_eq!(text(nested), "one two");
    let plain = "BT /F 12 Tf 20 200 Td /P <</MCID 1>> BDC (plain) Tj EMC ET";
    assert_eq!(text(plain), "plain");
}
