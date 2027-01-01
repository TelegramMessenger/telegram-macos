use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap().trim_end_matches('\n').to_owned()
}

#[test]
fn keeps_action_item_boxes() {
    let item = |state: &str, text: &str| {
        format!(r#"<div data-task-local-id="a1" data-task-state="{state}">{text}</div>"#)
    };
    let list = format!(
        r#"<div data-node-type="actionList" data-task-list-local-id="l1">{}{}</div>"#,
        item("DONE", "ship"),
        item("TODO", "test")
    );
    assert_eq!(text(&list), "\u{2611} ship\n\u{2610} test");
    assert_eq!(text(&item("OTHER", "plain")), "plain");
    assert_eq!(text(r#"<div data-task-state="DONE">plain</div>"#), "plain");
}
