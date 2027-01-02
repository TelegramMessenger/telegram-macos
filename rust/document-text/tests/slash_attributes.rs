use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap().trim_end_matches('\n').to_owned()
}

#[test]
fn slash_after_tag_name_keeps_first_attribute_for_tasks_and_slack() {
    let checklist = r#"<ul><li/role="checkbox" aria-checked="true" aria-level="2">done</li></ul>"#;
    assert_eq!(text(checklist), "  \u{2611} done");
    let action = r#"<div/data-task-local-id="a1" data-task-state="DONE">ship</div>"#;
    assert_eq!(text(action), "\u{2611} ship");
    let emoji = r#"<div><img/src="https://a.slack-edge.com/1f389.png" alt=":tada:" data-stringify-type="emoji"></div>"#;
    assert_eq!(text(emoji), "\u{1f389}");
    let br = r#"<div>a<span/data-stringify-type="paragraph-break"></span>b</div>"#;
    assert_eq!(text(br), "a\n\nb");
    let indent = r#"<ul/data-stringify-type="unordered-list" data-indent="1"><li>item</li></ul>"#;
    assert_eq!(text(indent), "  \u{25e6} item");
}
