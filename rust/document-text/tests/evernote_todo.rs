use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn evernote_checklist_keeps_which_items_are_done() {
    let data = r#"<div><en-todo checked="true"/>Call the bank</div><div><en-todo checked="false"/>Book the flight</div><div><en-todo/>Pack</div>"#;
    assert_eq!(text(data), "☑ Call the bank\n☐ Book the flight\n☐ Pack\n");
}

#[test]
fn evernote_checklist_with_closing_tags_and_other_spellings() {
    let data = r#"<div><en-todo checked="true"></en-todo>Done</div><div><EN-TODO CHECKED=TRUE>Shout</EN-TODO></div><div><en-todo checked="TRUE"/>Mixed</div>"#;
    assert_eq!(text(data), "☑ Done\n☑ Shout\n☑ Mixed\n");
}

#[test]
fn evernote_checkbox_in_a_list_item_and_a_table_cell() {
    let data = r#"<ul><li><en-todo checked="true"/>a</li></ul><table><tr><td><en-todo/></td><td>b</td></tr></table>"#;
    assert_eq!(text(data), "• ☑ a\n☐\tb\n");
}
