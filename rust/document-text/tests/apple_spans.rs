use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn apple_mail_converted_spaces_are_plain_spaces() {
    let data = "<html><head><meta http-equiv=\"content-type\" content=\"text/html; charset=utf-8\"></head>\
<body style=\"word-wrap: break-word; -webkit-nbsp-mode: space; line-break: after-white-space;\">\
<div>Hello<span class=\"Apple-converted-space\">&nbsp;</span><b>world</b><span class=\"Apple-converted-space\">&nbsp;</span>again</div>\
<div>two<span class=\"Apple-converted-space\">&nbsp;</span> gaps</div>\
<div style=\"font-family: Menlo\">code<span class=\"Apple-converted-space\">&nbsp;&nbsp;&nbsp;</span>spaced</div></body></html>";
    assert_eq!(text(data), "Hello world again\ntwo  gaps\ncode   spaced\n");
}

#[test]
fn other_no_break_spaces_stay() {
    let data = "<div>a&nbsp;b<span class=\"Apple-converted-space-x\">&nbsp;</span>c<span class=\"x\">&nbsp;</span>d\
<span class=\"Apple-converted-space\"><b>&nbsp;</b></span>e<span class=\"Apple-converted-space\">x</span></div>";
    assert_eq!(text(data), "a\u{a0}b\u{a0}c\u{a0}d\u{a0}ex\n");
}

#[test]
fn textedit_tab_spans_are_tabs_even_without_the_stylesheet() {
    let data = "<p class=\"p1\"><b>Title</b></p><p class=\"p2\"><br></p>\
<p class=\"p1\"><span class=\"Apple-tab-span\">\t</span>Indented</p>\
<p class=\"p3\"><span class=\"Apple-tab-span\">\t</span><span class=\"Apple-tab-span\">\t</span>Twice</p>\
<p class=\"p1\">Name<span class=\"Apple-tab-span\" style=\"white-space:pre\">\t</span>Qty</p>";
    assert_eq!(text(data), "Title\n\n\tIndented\n\t\tTwice\nName\tQty\n");
}
