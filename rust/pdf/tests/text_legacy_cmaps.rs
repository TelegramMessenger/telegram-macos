#![forbid(unsafe_code)]
use telegram_pdf::{
    Document,
    font::{FontSource, Style},
};

struct Recorder;

impl FontSource for Recorder {
    fn replacements(&self, _: Style) -> Vec<&[u8]> {
        Vec::new()
    }
    fn decode(&self, encoding: u32, bytes: &[u8]) -> Option<String> {
        let hex: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
        Some(format!("[{encoding:x}:{hex}]"))
    }
}

fn text(encoding: &str, content: &str) -> String {
    let pdf = format!(
        "%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n\
         2 0 obj<</Type/Pages/Kids[3 0 R]/MediaBox[0 0 300 300]>>endobj\n\
         3 0 obj<</Type/Page/Contents 4 0 R/Resources<</Font<</F 5 0 R>>>>>>endobj\n\
         4 0 obj<</Length {}>>stream\n{content}\nendstream endobj\n\
         5 0 obj<</Type/Font/Subtype/Type0/BaseFont/Sample/Encoding/{encoding}\
         /DescendantFonts[<</Subtype/CIDFontType0/BaseFont/Sample/DW 1000>>]>>endobj\n",
        content.len()
    );
    Document::with_options(pdf.as_bytes(), &|| false, &(), &Recorder).expect("document").text(0).expect("text")
}

#[test]
fn shift_jis_single_bytes_include_a0_and_the_top_three_codes() {
    assert_eq!(text("90ms-RKSJ-H", "BT /F 12 Tf 20 200 Td <a0fdfe8140> Tj ET"), "[8:a0][8:fd][8:fe][8:8140]");
}

#[test]
fn the_taiwan_euc_cmap_is_not_read_as_japanese_euc() {
    assert_eq!(text("CNS-EUC-H", "BT /F 12 Tf 20 200 Td <a4a1> Tj ET"), "[80000931:a4a1]");
}

#[test]
fn the_plain_jis_cmaps_read_two_bytes_of_the_jis_table_as_euc() {
    for name in ["H", "78-H", "Add-H", "NWP-H"] {
        assert_eq!(text(name, "BT /F 12 Tf 20 200 Td <30212422> Tj ET"), "[3:b0a1][3:a4a2]", "{name}");
    }
    for name in ["V", "Ext-V"] {
        assert_eq!(text(name, "BT /F 12 Tf 20 200 Td <30212422> Tj ET"), "[3:b0a1]\n[3:a4a2]", "{name}");
    }
}
