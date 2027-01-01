use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn word_for_the_web_paragraph_marks_leave_no_no_break_space() {
    let data = "<div class=\"OutlineElement Ltr SCXW1 BCX0\"><p class=\"Paragraph SCXW1 BCX0\" paraid=\"1\">\
<span data-contrast=\"auto\" class=\"TextRun SCXW1 BCX0\" lang=\"EN-US\" style=\"font-weight:bold\"><span class=\"NormalTextRun SCXW1 BCX0\">Bold title</span></span>\
<span class=\"EOP SCXW1 BCX0\" data-ccp-props=\"{&quot;134233279&quot;:true}\">&nbsp;</span></p></div>\
<div class=\"ListContainerWrapper SCXW1 BCX0\"><ul class=\"BulletListStyle1 SCXW1 BCX0\">\
<li data-leveltext=\"\" data-font=\"Symbol\" data-listid=\"1\" aria-level=\"1\" class=\"OutlineElement Ltr SCXW1 BCX0\">\
<p class=\"Paragraph SCXW1 BCX0\"><span class=\"TextRun SCXW1 BCX0\"><span class=\"NormalTextRun SCXW1 BCX0\">Item one</span></span>\
<span class=\"EOP SCXW1 BCX0\">&nbsp;</span></p></li></ul></div>";
    assert_eq!(text(data), "Bold title\n• Item one\n");
}

#[test]
fn only_an_empty_paragraph_mark_is_dropped() {
    let data = "<p>a<span class=\"EOP\"> </span></p><p>c<span class=\"EOP x\">&nbsp;</span></p>\
<p>d<span class=\"EOP\">text</span></p><p>e<span class=\"EOPS\">&nbsp;</span>f</p><p>g<span class=\"x EOP\"><b>&nbsp;</b></span>h</p>";
    assert_eq!(text(data), "a\nc\ndtext\ne\u{a0}f\ng\u{a0}h\n");
}
