use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap().trim_end_matches('\n').to_owned()
}

const BREAK: &str = r#"<span class="c-mrkdwn__br" data-stringify-type="paragraph-break"></span>"#;

#[test]
fn keeps_emoji_pictures() {
    let picture = |file: &str, name: &str| {
        format!(
            r#"<img src="https://a.slack-edge.com/production-standard-emoji-assets/14.0/apple-medium/{file}" alt="{name}" data-stringify-type="emoji">"#
        )
    };
    let wave = picture("1f44b-1f3fd@2x.png", ":wave::skin-tone-4:");
    let tada = picture("1f389.png", ":tada:");
    assert_eq!(text(&format!("<div>hi {wave} done {tada}</div>")), "hi \u{1f44b}\u{1f3fd} done \u{1f389}");
    let custom = r#"<img src="https://emoji.slack-edge.com/T1/party/abc.png" alt=":party:" data-stringify-type="emoji">"#;
    assert_eq!(text(&format!("<div>go {custom}</div>")), "go :party:");
    assert_eq!(text(r#"<div>a <img src="https://example.com/1f389.png" alt=":tada:">b</div>"#), "a b");
}

#[test]
fn keeps_paragraph_breaks() {
    assert_eq!(text(&format!("<div>some of{BREAK}choose one</div>")), "some of\n\nchoose one");
    assert_eq!(text(&format!("<div>{BREAK}first</div>")), "first");
    let after_list = format!("<ul><li>one</li></ul><div>{BREAK}next</div>");
    assert_eq!(text(&after_list), "• one\n\nnext");
}

#[test]
fn keeps_list_levels() {
    let list = |level: u8, item: &str| {
        format!(r#"<ul data-stringify-type="unordered-list" data-indent="{level}"><li>{item}</li></ul>"#)
    };
    let data = [list(0, "ship"), list(1, "tests"), list(2, "unit"), list(0, "done")].concat();
    assert_eq!(text(&data), "• ship\n  ◦ tests\n    ▪ unit\n• done");
    let item = r#"<ul><li data-stringify-indent="1">tests</li></ul>"#;
    assert_eq!(text(item), "  ◦ tests");
    assert_eq!(text(&list(255, "far")), format!("{:16}▪ far", ""));
    assert_eq!(text(r#"<ul data-indent="3"><li>plain</li></ul>"#), "• plain");
}
