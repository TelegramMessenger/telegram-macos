use super::*;

#[test]
fn allow_and_silent_shake_when_input_is_clamped() {
    let source = r#"meta presentation = "modal"
import ui
state amount = ""
on input(id, text) {
    if utf16(text) > 4 {
        amount = "1000"
        ui.shake(id, true)
    }
}
Screen {
    Card { InputRow(text: $amount, id: "price", allow: "[0-9.,]") }
    Card { InputRow(text: $amount, id: "plain") }
}"#;
    let env = ui_environment();
    let options = loom_compiler::Options { prelude: env.prelude.as_ref(), ..language::options(&env.libraries) };
    let doc = loom_compiler::compile(source, &options).unwrap().document;
    let calls = [language::binding("ui.shake", Kind::Action, Trust::App, [1, 2])];
    let mut p = Page::open(&doc, Trust::App, &[], &calls, Default::default());
    for (id, allow) in [("price", "[0-9.,]"), ("plain", "")] {
        let i = p.find(id).unwrap();
        assert_eq!(p.session.instances()[i].kind, NodeKind::TextField as u8);
        assert_eq!(p.property(i, PropKey::Allow), Some(allow.into()));
    }
    type_text(&mut p, "price", "12.5");
    assert_eq!(p.value("amount"), "12.5".into());
    assert!(p.performed().is_empty());
    type_text(&mut p, "price", "99999");
    assert_eq!(p.value("amount"), "1000".into());
    assert_eq!(p.property(p.find("price").unwrap(), PropKey::Binding), Some("1000".into()));
    assert_eq!(p.performed(), [("ui.shake".into(), vec!["price".into(), true.into()])]);
}
