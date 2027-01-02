use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn a_textarea_keeps_its_lines_and_spaces() {
    assert_eq!(
        text("<p>Note: <textarea name=n>one\n  two\nthree</textarea> sent</p>"),
        "Note: one\n  two\nthree sent\n"
    );
    assert_eq!(text("<textarea>\nfirst\nsecond</textarea>"), "first\nsecond");
    assert_eq!(text("<form><label>Bio</label> <textarea rows=3>a\r\nb</textarea></form>"), "Bio a\nb\n");
}

#[test]
fn text_of_a_textarea_is_not_markup() {
    assert_eq!(text("<textarea><b>bold</b> &amp; &lt;i&gt;</textarea>"), "<b>bold</b> & <i>");
    assert_eq!(text("<p>a</p><TEXTAREA>x</TEXTAREA ><p>b</p>"), "a\nx\nb\n");
}

#[test]
fn hidden_and_unclosed_textareas_are_handled() {
    assert_eq!(text("<p>a<textarea hidden>secret</textarea>b</p>"), "ab\n");
    assert_eq!(text("<p>a<textarea style='display:none'>secret</textarea> b</p>"), "a b\n");
    assert_eq!(text("<p>a <textarea></textarea> b</p>"), "a b\n");
    assert_eq!(text("<p>a <textarea>open"), "a open");
}
