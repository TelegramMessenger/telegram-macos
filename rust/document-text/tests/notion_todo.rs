use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn notion_to_do_list_keeps_which_tasks_are_done() {
    let data = concat!(
        r#"<ul id="a1" class="to-do-list"><li><div class="checkbox checkbox-on"></div> "#,
        r#"<span class="to-do-children-checked">Book the hotel</span></li>"#,
        r#"<li><div class="checkbox checkbox-off"></div> <span class="to-do-children-unchecked">Pack</span></li></ul>"#
    );
    assert_eq!(text(data), "\u{2611} Book the hotel\n\u{2610} Pack\n");
}

#[test]
fn notion_boxes_are_read_outside_a_list_and_with_other_classes() {
    let data = r#"<div><div class="checkbox checkbox-on" style="x:y"></div> Done</div><div><div class="checkbox-off checkbox"></div>Open</div>"#;
    assert_eq!(text(data), "\u{2611} Done\n\u{2610} Open\n");
    assert_eq!(text(r#"<div class="checkbox-ongoing">Plain</div>"#), "Plain\n");
}

#[test]
fn other_lists_of_an_exported_notion_page_keep_their_bullets() {
    let data = r#"<ul class="bulleted-list"><li>a</li></ul><ol class="numbered-list"><li>b</li></ol>"#;
    assert_eq!(text(data), "\u{2022} a\n1. b\n");
}
