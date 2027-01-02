use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn ruby_fallback_parentheses_are_not_displayed() {
    let data = "<p><ruby>\u{6f22}<rp>(</rp><rt>kan</rt><rp>)</rp>\u{5b57}<rp>(</rp><rt>ji</rt><rp>)</rp></ruby> end</p>";
    assert_eq!(text(data), "\u{6f22}kan\u{5b57}ji end\n");
}

#[test]
fn a_datalist_is_not_displayed() {
    let data = r#"<p>City <input list="c" value="Oslo"><datalist id="c"><option>Oslo</option><option>Rome</option></datalist> end</p>"#;
    assert_eq!(text(data), "City end\n");
}

#[test]
fn a_dialog_is_displayed_only_when_it_is_open() {
    assert_eq!(text("<p>a</p><dialog>closed<button>Close</button></dialog><p>b</p>"), "a\nb\n");
    assert_eq!(text("<p>a</p><dialog open>shown</dialog><dialog OPEN=\"\">also</dialog><p>b</p>"), "a\nshown\nalso\nb\n");
}
