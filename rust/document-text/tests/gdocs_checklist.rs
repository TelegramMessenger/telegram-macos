use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap().trim_end_matches('\n').to_owned()
}

fn item(is_checked: bool, level: u8, text: &str) -> String {
    let state = if is_checked { "checked" } else { "unchecked" };
    format!(
        r#"<li dir="ltr" role="checkbox" aria-checked="{is_checked}" aria-level="{level}" style="list-style-type:none"><img src="data:image/png;base64,AA" width="18" height="18" alt="{state}" aria-roledescription="checkbox"><p dir="ltr" role="presentation"><span>{text}</span></p></li>"#
    )
}

#[test]
fn keeps_checklist_boxes() {
    let data = format!("<ul>{}<ul>{}</ul>{}</ul>", item(true, 1, "done"), item(false, 2, "inner"), item(false, 1, "open"));
    assert_eq!(text(&data), "\u{2611} done\n  \u{2610} inner\n\u{2610} open");
}

#[test]
fn reads_the_state_only_from_a_checkbox_item() {
    assert_eq!(text(r#"<ul><li aria-checked="true">plain</li></ul>"#), "• plain");
    assert_eq!(text(r#"<ul><li role="menuitem" aria-checked="true">plain</li></ul>"#), "• plain");
    assert_eq!(text(&format!("<ul>{}</ul>", item(true, 255, "far"))), format!("{:16}\u{2611} far", ""));
}
