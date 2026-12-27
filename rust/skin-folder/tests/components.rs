#![forbid(unsafe_code)]

use telegram_skin_folder::components::reference;

#[test]
fn swift_components_and_markdown() {
    let source = "let gap = 2\ncomponent Row(id, count, enabled, items, title, mode = pick(1, [2,3])) {\n  content\n}\ncomponent Empty() { bag.content }";
    let docs = "| `gap` | 2 | Margin |\n| `Row(...)` | A<br>line | B |\n| `Row` | Later |\n";
    let page = reference(source, docs).unwrap();
    assert_eq!(page.components[0].line, 2);
    assert_eq!(page.components[1].line, 5);
    assert_eq!(page.components[0].summary.as_deref(), Some("A<br>line | B"));
    assert_eq!(page.markdown(), concat!(include_str!("components.txt"), "\n"));
}

#[test]
fn swift_characters_and_line_breaks() {
    let source =
        "component Écho(a=\"x,y\", b==c) { content\u{301} }\r\ncomponent C() { {\u{301} }\nlet a = b\r\nlet b = c";
    let page = reference(source, "| `E\u{301}cho` | Match |").unwrap();
    assert_eq!(page.components.len(), 1);
    let first = &page.components[0];
    assert_eq!(first.summary.as_deref(), Some("Match"));
    assert_eq!(first.signature(), "Écho(a: \"x,y\", b: =c)");
    assert_eq!(first.definition, source.split_once("\nlet a").unwrap().0);
    assert_eq!(page.constants.len(), 1);
    assert_eq!(page.constants[0].value, "b\r\nlet b = c");
}

#[test]
fn ambiguous_word_boundary_returns_no_partial_reference() {
    assert!(reference("component A() {}\ncomponent B() { content🙂 }", "").is_none());
}
