use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn quill_checklists_keep_the_state_and_depth_of_each_item() {
    let data = concat!(
        r#"<ul><li data-list="checked">Milk<ul><li data-list="unchecked">Oat milk</li></ul></li>"#,
        r#"<li data-list="unchecked">Bread</li><li data-list="checked">Tea</li></ul>"#
    );
    assert_eq!(text(data), "☑ Milk\n  ☐ Oat milk\n☐ Bread\n☑ Tea\n");
    assert_eq!(text("<ul><li data-list=bullet>A</li><li>B</li></ul>"), "• A\n• B\n");
}

#[test]
fn lexical_keeps_subtasks_under_their_parent_without_an_explicit_level() {
    let data = concat!(
        r#"<ul __lexicallisttype="check"><li role="checkbox" aria-checked="true" value="1">Pack"#,
        r#"<ul __lexicallisttype="check"><li role="checkbox" aria-checked="false" value="1">Tent</li></ul></li>"#,
        r#"<li role="checkbox" aria-checked="false" value="2">Call</li></ul>"#,
    );
    assert_eq!(text(data), "☑ Pack\n  ☐ Tent\n☐ Call\n");
    assert_eq!(text(&data.replace("role=", "aria-level=1 role=")), "☑ Pack\n☐ Tent\n☐ Call\n");
    for depth in [8, 9, 10] {
        let lists = format!("{}<li role=checkbox aria-checked=true>Pack</li>{}", "<ul>".repeat(depth), "</ul>".repeat(depth));
        assert_eq!(text(&lists), format!("{}☑ Pack\n", "  ".repeat(depth.min(9) - 1)));
    }
}

#[test]
fn tiptap_keeps_the_box_on_the_first_line_of_the_task() {
    let data = concat!(
        r#"<ul data-type="taskList"><li data-checked="true" data-type="taskItem">"#,
        r#"<label><input type="checkbox" checked="checked"><span></span></label><div><p>Pack</p></div></li>"#,
        r#"<li data-checked="false" data-type="taskItem">"#,
        r#"<label><input type="checkbox"><span></span></label><div><p>Call</p></div></li></ul>"#,
    );
    assert_eq!(text(data), "☑ Pack\n☐ Call\n");
    assert_eq!(text(&data.replace("Pack", "Pack</p><p>Tent")), "☑ Pack\nTent\n☐ Call\n");
    assert_eq!(text(&data.replace("<input", "<input hidden")), "• Pack\n• Call\n");
    assert_eq!(text("<ul><li><label><input type=checkbox></label>Milk</li></ul>"), "• ☐ Milk\n");
}

#[test]
fn github_task_list_keeps_which_items_are_done() {
    let data = r#"<div class="markdown-body"><h2 dir="auto">Plan</h2>
<ul class="contains-task-list">
<li class="task-list-item"><input type="checkbox" id="" disabled="" class="task-list-item-checkbox"> write the parser</li>
<li class="task-list-item"><input type="checkbox" id="" disabled="" class="task-list-item-checkbox" checked=""> add tests</li>
<li class="task-list-item"><input class="task-list-item-checkbox" type="checkbox" disabled checked> ship</li>
</ul></div>"#;
    assert_eq!(text(data), "Plan\n• ☐ write the parser\n• ☑ add tests\n• ☑ ship\n");
}

#[test]
fn checkbox_glyph_is_kept_for_other_spellings_and_skipped_when_it_is_not_a_checkbox() {
    assert_eq!(text("<p><INPUT TYPE=CHECKBOX CHECKED>Yes <input type=checkbox>No</p>"), "☑ Yes ☐ No\n");
    assert_eq!(text("<p><input type=radio checked> a <input type=text value=x> b <input checked> c</p>"), "a b c\n");
    assert_eq!(text("<p>x <input type=checkbox style='display:none'> y <input type=checkbox hidden checked> z</p>"), "x y z\n");
    assert_eq!(text("<p>a<input type=checkbox aria-checked=true data-note='checked'>b</p>"), "a☐ b\n");
}

#[test]
fn checkbox_in_a_table_cell_and_a_list_marker_line() {
    let data = "<table><tr><td><input type=checkbox checked></td><td>Done</td></tr><tr><td><input type=checkbox></td><td>Open</td></tr></table>";
    assert_eq!(text(data), "☑\tDone\n☐\tOpen\n");
}
