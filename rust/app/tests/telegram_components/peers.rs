use super::*;
use language::{binding, input, list, record};
const SOURCE: &str = r#"import peers
state ids = []
state opened = ""
state peers = [] from peers.get(ids)
on open(id) { opened = id }
Screen {
    Card {
        for p, i in peers {
            if i > 0 { RowSeparator(inset: 46) }
            PeerRow(id: p.id, avatar: p.avatar, title: p.title, status: p.status, statusColor: p.statusColor)
        }
    }
}"#;

fn peer(id: &str, title: &str, status: &str, color: &str) -> Value {
    record([
        ("id", id.into()),
        ("title", title.into()),
        ("status", status.into()),
        ("statusColor", color.into()),
        ("avatar", Value::string(&format!("peer:{id}"))),
    ])
}

#[test]
fn rows_follow_peers_source_and_tap_opens_bob() {
    let env = component_environment("peers");
    let options = loom_compiler::Options { prelude: env.prelude.as_ref(), ..language::options(&env.libraries) };
    let doc = loom_compiler::compile(SOURCE, &options).unwrap().document;
    let ids = list([Value::from("101"), 202.into()]);
    let calls = [binding("peers.get", Kind::Source, Trust::App, [1, 1])];
    let mut p = Page::open(&doc, Trust::App, &[("ids", ids.clone())], &calls, Default::default());
    let (slot, generation, args) = subscription(&p, "peers.get");
    assert_eq!(args, [ids]);
    assert!(p.find("101").is_none());
    let both = list([peer("101", "Alice", "online", "accent"), peer("202", "Bob", "last seen recently", "secondary")]);
    p.session.step(&[Event::Source { slot, generation, value: input(&both) }]).unwrap();
    let avatars: Vec<_> = p
        .kinds(NodeKind::Image)
        .into_iter()
        .filter_map(|i| p.property(i, PropKey::Image))
        .map(|v| v.text())
        .filter(|s| s.starts_with("peer:"))
        .collect();
    assert_eq!(avatars, ["peer:101", "peer:202"]);
    assert_eq!(p.texts(), ["Alice", "online", "Bob", "last seen recently"]);
    p.tap("202");
    assert_eq!(p.value("opened"), "202".into());
    let bob = list([peer("202", "Bob", "online", "accent")]);
    p.session.step(&[Event::Source { slot, generation, value: input(&bob) }]).unwrap();
    assert_eq!(p.texts(), ["Bob", "online"]);
}

#[test]
fn peers_get_requires_app_trust() {
    let env = component_environment("peers");
    let options = loom_compiler::Options {
        trust: loom_compiler::Trust::User,
        prelude: env.prelude.as_ref(),
        ..language::options(&env.libraries)
    };
    let error = loom_compiler::compile(SOURCE, &options).err().unwrap();
    assert!(error.message.contains("peers.get"), "{error}");
}
