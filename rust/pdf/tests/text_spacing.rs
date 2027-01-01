#![forbid(unsafe_code)]
use telegram_pdf::Document;

fn text(content: &str) -> String {
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type0/BaseFont/HeiseiMin-W3/Encoding/UniJIS-UCS2-H\
         /DescendantFonts[<</Subtype/CIDFontType0/BaseFont/HeiseiMin-W3/DW 1000\
         /CIDSystemInfo<</Registry(Adobe)/Ordering(Japan1)/Supplement 6>>>>]>>endobj\n",
        content.len()
    );
    Document::open(pdf.as_bytes(), &()).expect("document").text(0).expect("text")
}

#[test]
fn justified_and_letter_spaced_ideographs_and_kana_stay_together() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td [<3042> -300 <3044> -500 <3046>] TJ ET"), "あいう");
    assert_eq!(text("BT /F 12 Tf 3 Tc 20 200 Td <304230443046> Tj ET"), "あいう");
    assert_eq!(text("BT /F 12 Tf 4 Tc 20 200 Td <65E5672C8A9E> Tj ET"), "日本語");
}

#[test]
fn thai_letters_and_vowels_spread_by_spacing_stay_together() {
    assert_eq!(text("BT /F 12 Tf 3 Tc 20 200 Td <0E010E510E22> Tj ET"), "ก๑ย");
}

#[test]
fn a_gap_between_cjk_and_latin_or_a_real_space_still_separates_words() {
    assert_eq!(text("BT /F 12 Tf 20 200 Td [<65E5> -600 <0041>] TJ ET"), "日 A");
    assert_eq!(text("BT /F 12 Tf 20 200 Td [<0041> -600 <0042>] TJ ET"), "A B");
    assert_eq!(text("BT /F 12 Tf 20 200 Td <65E500203042> Tj ET"), "日 あ");
}
