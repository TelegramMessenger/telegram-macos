#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn page(font: &str, content: &str, objects: &str) -> Vec<u8> {
    format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<<{font}>>endobj\n{objects}",
        content.len()
    )
    .into_bytes()
}

fn text(font: &str, content: &str, objects: &str) -> String {
    let bytes = page(font, content, objects);
    Document::open(&bytes, &()).expect("document").text(0).expect("text")
}

fn differences(names: &str) -> String {
    format!(
        "/Type/Font/Subtype/Type1/BaseFont/ABCDEF+CMR10/Encoding<</Type/Encoding/Differences[65{names}]>>\
         /FirstChar 65/LastChar 80/Widths[600 600 600 600 600 600 600 600 600 600 600 600]"
    )
}

#[test]
fn ligature_and_sequence_names_of_pdftex_and_xetex_spell_every_letter() {
    let names = "/f_i/f_f_i/f_l.alt/T_h/uni00660069/uni00410042.ss01/uni0041_uni0042/u0041_u1F600/uni00410042";
    let content = "BT /F 12 Tf 20 200 Td (A) Tj (B) Tj (C) Tj (D) Tj (E) Tj (F) Tj (G) Tj (H) Tj (I) Tj ET";
    let shown = text(&differences(names), content, "");
    assert_eq!(shown, "fiffiflThfiABABA\u{1F600}AB");
}

#[test]
fn names_that_only_number_a_glyph_still_give_no_text() {
    let shown = text(&differences("/g12/cid5/_/Gxx"), "BT /F 12 Tf 20 200 Td (ABCD) Tj ET", "");
    assert_eq!(shown, "");
}

#[test]
fn a_map_to_unicode_may_name_a_ligature_in_a_char_entry() {
    let map = "1 beginbfchar <01> /f_f_i endbfchar";
    let objects = format!("6 0 obj<</Length {}>>stream\n{map}\nendstream endobj\n", map.len());
    let font = "/Type/Font/Subtype/Type1/BaseFont/Foo/ToUnicode 6 0 R/FirstChar 1/Widths[500]";
    assert_eq!(text(font, "BT /F 12 Tf 20 200 Td <01> Tj ET", &objects), "ffi");
}
