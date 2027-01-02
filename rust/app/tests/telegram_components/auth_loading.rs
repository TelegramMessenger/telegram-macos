use super::*;
use loom_runtime::layout::tree::Kind;

#[test]
fn embedded_spinner_stays_centered_and_passive() {
    let s = screen("AuthUI", "auth.loading");
    let d = &s.document;
    assert!(d.meta.get("presentation").is_none());
    assert!(d.meta.get("analytics").is_none());
    assert_eq!(d.meta.get("background"), Some(&"clear".into()));
    assert_eq!(d.meta.get("acceptsFocus"), Some(&false.into()));
    let calls = bindings(&s, &["ui.done"]);
    let mut v = View::open(d, &[], Opening { size: [380., 300.], ..CHAT }, &calls, Default::default());
    let root = v.page.snapshot().unwrap().layout.root();
    assert_eq!(v.tree().n(root).kind, Kind::ZStack);
    let children = v.children(root);
    assert_eq!(children.len(), 1);
    let spinner = children[0];
    assert_eq!(v.tree().n(spinner).kind, Kind::Spinner);
    let i = v.page.snapshot().unwrap().layout.instance(spinner).unwrap() as usize;
    assert_eq!(v.property(i, PropKey::Foreground), Some("text".into()));
    let props = v.session().instances()[i].properties.slice(v.session().properties()).unwrap();
    assert!(!props.iter().any(|p| p.key == PropKey::OnTap as u16 && p.action.is_some()));
    assert_eq!(v.frame(spinner), [170., 130., 40., 40.]);
    v.size = [381., 551.];
    v.layout();
    assert_eq!(v.frame(spinner), [171., 256., 40., 40.]);
    for event in ["appear", "reappear", "primary", "submit", "close", "key"] {
        assert!(!v.session().has_handler(event));
    }
    assert!(d.state.is_empty() && d.sources.is_empty() && d.actions.is_empty());
    assert!(v.session().effects().is_empty());
}
