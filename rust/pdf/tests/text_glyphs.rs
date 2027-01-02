#![forbid(unsafe_code)]
use telegram_pdf::Document;

const FONT: &[u8] = include_bytes!("../../../skins/OfficialSkins/Fonts/OpenSans-Regular.ttf");

fn text(content: &str, extra: &str, map: &[u8]) -> String {
    let unicode = "1 beginbfrange <002B> <002B> <0058> endbfrange";
    let mut pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type0/BaseFont/AAAAAA+OpenSans/Encoding/Identity-H{extra}\
         /DescendantFonts[<</Subtype/CIDFontType2/BaseFont/AAAAAA+OpenSans/DW 600/CIDToGIDMap {}\
         /CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>\
         /FontDescriptor<</Type/FontDescriptor/FontName/AAAAAA+OpenSans/Flags 4/FontFile2 6 0 R>>>>]>>endobj\n\
         7 0 obj<</Length {}>>stream\n",
        content.len(),
        if map.is_empty() { "/Identity" } else { "8 0 R" },
        map.len()
    )
    .into_bytes();
    pdf.extend(map);
    pdf.extend(b"\nendstream endobj\n");
    pdf.extend(format!("8 0 obj<</Length {}>>stream\n", map.len()).bytes());
    pdf.extend(map);
    pdf.extend(format!("\nendstream endobj\n6 0 obj<</Length {}>>stream\n", FONT.len()).bytes());
    pdf.extend(FONT);
    pdf.extend(b"\nendstream endobj\n");
    pdf.extend(format!("9 0 obj<</Length {}>>stream\n{unicode}\nendstream endobj\n", unicode.len()).bytes());
    Document::open(&pdf, &()).expect("document").text(0).expect("text")
}

#[test]
fn glyph_numbers_of_an_embedded_truetype_font_read_through_its_character_map() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td <002B004C> Tj ET", "", &[]), "Hi");
    assert_eq!(text("BT /F 12 Tf 20 200 Td <0024004800AB> Tj ET", "", &[]), "Ae\u{e9}");
}

#[test]
fn glyph_numbers_go_through_the_cid_to_gid_map_first() {
    let map = [0, 0, 0, 0x2b, 0, 0x4c];
    assert_eq!(text("BT /F 12 Tf 20 200 Td <00010002> Tj ET", "", &map), "Hi");
}

#[test]
fn a_to_unicode_map_still_wins_over_the_font() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td <002B> Tj ET", "/ToUnicode 9 0 R", &[]), "X");
}
