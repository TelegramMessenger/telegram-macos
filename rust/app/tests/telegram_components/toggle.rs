use super::*;
use loom_runtime::session::Input;

#[test]
fn change_in_loop_reads_row_index_and_new_value() {
    let mut p = Page::new(
        r#"state rows = [["id": "a"], ["id": "b"]]
state on = false
VStack {
    for row, i in rows key row.id {
        Toggle(isOn: $on).onChange { emit("changed", row.id, i, newValue) }
    }
}"#,
    );
    let toggles = p.kinds(NodeKind::Toggle);
    assert_eq!(toggles.len(), 2);
    let instance = toggles[1];
    let props = p.session.instances()[instance].properties.slice(p.session.properties()).unwrap();
    let slot = props.iter().find_map(|p| p.binding).unwrap();
    p.session
        .step(&[
            Event::Set(slot, Input::Bool(true)),
            Event::ActivateWith {
                instance: instance as u32,
                property: PropKey::OnChange as u16,
                arguments: &[Input::Bool(true)],
            },
        ])
        .unwrap();
    assert_eq!(p.emitted(), [("changed".into(), vec!["b".into(), 1.into(), true.into()])]);
}
