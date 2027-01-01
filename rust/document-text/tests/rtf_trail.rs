use telegram_document_text::rtf;

fn text(body: &str, page: u16) -> String {
    let document = format!("{{\\rtf1\\ansi\\ansicpg{page} {body}}}");
    rtf::read(document.as_bytes(), true, |_| true).expect("a document").text
}

#[test]
fn an_escaped_second_byte_belongs_to_its_letter() {
    assert_eq!(text(r"\'83\{\'81[\'83\'8b", 932), "ボール");
    assert_eq!(text(r"\'83\}\'93\'fa", 932), "マ日");
    assert_eq!(text(r"\'95\\\'8e\'a6", 932), "表示");
    assert_eq!(text(r"\'b3\\\'a5\\x", 950), "許功x");
}

#[test]
fn an_escaped_sign_on_its_own_stays_a_sign() {
    assert_eq!(text(r"\'93\'fa\{\}\\", 932), "日{}\\");
    assert_eq!(text(r"\'e9\{\}\\", 1252), "é{}\\");
}
