use telegram_document_text::html;

fn text(data: &str) -> String {
    let plain = html::read(data.as_bytes(), false, |_| false).unwrap();
    let sanitized = html::read(data.as_bytes(), true, |_| false).unwrap();
    assert_eq!(plain.text, sanitized.text);
    String::from_utf8(plain.text).unwrap()
}

#[test]
fn checkbox_divs_keep_their_state() {
    let data = concat!(
        r#"<div role="checkbox" aria-checked="true" tabindex="0">Milk</div>"#,
        r#"<div role="checkbox" aria-checked="false" tabindex="0">Bread</div>"#
    );
    assert_eq!(text(data), "\u{2611} Milk\n\u{2610} Bread\n");
    // an empty box with its label in a sibling block stays on its own line, as the blocks are laid out without CSS
    let keep = r#"<div class="item"><div role="checkbox" aria-checked="true"></div><div>Milk</div></div>"#;
    assert_eq!(text(keep), "\u{2611}\nMilk\n");
}

#[test]
fn inline_and_menu_checkboxes_follow_the_aria_roles() {
    let data = r#"<p><span role="checkbox" aria-checked="true">Sync</span> <span role="Switch" aria-checked="False">Dark</span> <span role="menuitemcheckbox" aria-checked="mixed">Some</span></p>"#;
    assert_eq!(text(data), "\u{2611} Sync \u{2610} Dark \u{2610} Some\n");
    assert_eq!(text(r#"<div role="checkbox aria-checked=true">x</div>"#), "x\n");
}

#[test]
fn other_roles_and_missing_states_stay_plain() {
    assert_eq!(text(r#"<div role="radio" aria-checked="true">A</div><div role="checkbox">B</div>"#), "A\nB\n");
    assert_eq!(text(r#"<div role="checkbox" aria-checked="maybe">C</div>"#), "C\n");
    assert_eq!(text(r#"<div role="presentation checkbox" aria-checked="true">D</div>"#), "D\n");
    let list = r#"<ul><li role="checkbox" aria-checked="true">E</li></ul>"#;
    assert_eq!(text(list), "\u{2611} E\n");
}
