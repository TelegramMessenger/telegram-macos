use telegram_document_text::html;

fn check(source: &str, expected: &str) {
    for sanitized in [false, true] {
        let parsed = html::read(source.as_bytes(), sanitized, |_| false).unwrap();
        assert_eq!(String::from_utf8(parsed.text).unwrap(), expected);
    }
}

#[test]
fn toast_ui_tasks_keep_their_boxes_in_the_editor_and_preview() {
    check(
        concat!(
            r#"<ul><li class="task-list-item checked" data-task="true" data-task-checked="true"><p>ship</p>"#,
            r#"<ul><li class="task-list-item" data-task="true"><p>test</p></li></ul></li>"#,
            r#"<li class="task-list-item" data-task="true"><p>ship</p></li><li><p>normal</p></li></ul>"#,
        ),
        "☑ ship\n  ☐ test\n☐ ship\n• normal\n",
    );
    check(
        concat!(
            r#"<ul><li data-task="" class="task-list-item">one</li>"#,
            r#"<li data-task-checked="" data-task="" class="task-list-item checked">two</li></ul>"#,
        ),
        "☐ one\n☑ two\n",
    );
}

#[test]
fn quill_one_groups_items_with_the_same_check_state() {
    check(
        concat!(
            r#"<ul data-checked="true"><li>ship</li><li>test</li></ul>"#,
            r#"<ul data-checked="false"><li>ship</li></ul><ul><li>normal</li></ul>"#,
        ),
        "☑ ship\n☑ test\n☐ ship\n• normal\n",
    );
    check(
        concat!(
            "<ul data-checked=true><li>one<ul data-checked=false><li>two</li></ul></li><li>three</li></ul>",
            "<ul data-checked><li>four</li></ul><ol data-checked=false><li>five</li></ol>",
        ),
        "☑ one\n  ☐ two\n☑ three\n• four\n1. five\n",
    );
}

#[test]
fn quill_steps_count_siblings_and_restart_under_the_next_parent() {
    check(
        concat!(
            "<ol><li>one</li><li class=ql-indent-1>step</li><li class=ql-indent-2>detail</li>",
            "<li class=ql-indent-2>detail</li><li class='ql-indent-1 ql-align-right'>step</li>",
            "<li class=ql-indent-2>detail</li><li>two</li><li class=ql-indent-1>step</li></ol>",
        ),
        "1. one\n  a. step\n    i. detail\n    ii. detail\n  b. step\n    i. detail\n2. two\n  a. step\n",
    );
    check(
        "<ol><li class=ql-indent-3>x</li><li class=ql-indent-8>y</li><li class=ql-indent-9>z</li></ol>",
        "      1. x\n                i. y\n1. z\n",
    );
    check(
        "<ol start=4><li class=ql-indent-0>A</li><li class=ql-indent-10>B</li><li class=xql-indent-1>C</li></ol>",
        "4. A\n5. B\n6. C\n",
    );
}

#[test]
fn quill_flat_bullets_and_tasks_keep_their_depth() {
    check(
        concat!(
            "<ul><li>one</li><li class=ql-indent-1>child</li></ul>",
            "<ul data-checked=true><li class=ql-indent-2>done</li></ul>",
            "<ul data-checked=false><li class=ql-indent-1>open</li><li>two</li></ul>",
        ),
        "• one\n  • child\n    ☑ done\n  ☐ open\n☐ two\n",
    );
}

#[test]
fn other_task_attributes_do_not_replace_list_markers() {
    check(
        concat!(
            "<ul><li class=task-list-item><input type=checkbox checked>one</li>",
            "<li data-task class=not-task-list-item>two</li><li data-task-checked>three</li>",
            "<li hidden class=task-list-item data-task data-task-checked>four</li></ul>",
        ),
        "• ☑ one\n• two\n• three\n",
    );
}
