use super::*;
use language::{binding, input, list, record};
use loom_compiler::{language::Fields, libraries::Library};

const PROBE: &str = r#"{"name":"probe","summary":"test","functions":[
    {"name":"peers","kind":"source","access":"public"},
    {"name":"linked","kind":"source","access":"public"},
    {"name":"unlink","parameters":["id"],"kind":"action","access":"public"},
    {"name":"setup","parameters":["id"],"kind":"action","access":"public"}
]}"#;

const SCREEN: &str = r#"
import ui
import probe
meta search = "searching"
meta rightButton = "bar"
state searching = false
state query = ""
state peers = [] from probe.peers()
state linked = "" from probe.linked()
state bar = ["image": "icon.chatSearch", "label": "VoiceOver.Common.Search", "hidden": true]
func matches(p) = query == "" || substring(lower(p.title), 0, count(query)) == lower(query)
on change(name) { bar["hidden"] = linked != "" || count(peers) < 5 }
on rightButton() { searching = !searching }
on search(text) { query = text }
on key(name) {
    let found = filter(peers, p => matches(p))
    if name == "delete" && linked != "" {
        probe.unlink(linked)
    } else if name == "search" {
        if linked == "" && count(peers) > 5 { searching = !searching }
    } else if name == "return" && linked == "" && query != "" && count(found) == 1 {
        probe.setup(found[0].id)
    } else {
        ui.pass()
    }
}
Screen {
    Card {
        for p in filter(peers, p => matches(p)) key p.id { Row(id: p.id) { RowTitle(text: p.title); Spacer() } }
    }
}
"#;

fn table() -> Page {
    let mut env = ui_environment();
    env.libraries.declare(Library::from_json(PROBE).unwrap());
    let options = loom_compiler::Options { prelude: env.prelude.as_ref(), ..language::options(&env.libraries) };
    let doc = loom_compiler::compile(SCREEN.trim(), &options).unwrap().document;
    assert_eq!(doc.meta.get("search"), Some(&"searching".into()));
    assert_eq!(doc.meta.get("rightButton"), Some(&"bar".into()));
    let calls = [
        binding("probe.peers", Kind::Source, Trust::Untrusted, [0, 0]),
        binding("probe.linked", Kind::Source, Trust::Untrusted, [0, 0]),
        binding("probe.unlink", Kind::Action, Trust::Untrusted, [1, 1]),
        binding("probe.setup", Kind::Action, Trust::Untrusted, [1, 1]),
        binding("ui.pass", Kind::Action, Trust::App, [0, 0]),
    ];
    Page::open(&doc, Trust::App, &[], &calls, Default::default())
}

fn peers(n: usize) -> Value {
    let titles = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta"];
    list(
        titles
            .iter()
            .take(n)
            .enumerate()
            .map(|(i, title)| record([("id", Value::string(&format!("p{i}"))), ("title", (*title).into())])),
    )
}

#[test]
fn sources_update_the_bar_button() {
    let mut p = table();
    let (slot, generation, _) = subscription(&p, "probe.peers");
    let (linked, revision, _) = subscription(&p, "probe.linked");
    let hidden = |p: &Page| p.value("bar").field("hidden").is_truthy();
    assert!(hidden(&p));
    p.session.step(&[Event::Source { slot, generation, value: input(&peers(6)) }]).unwrap();
    assert!(!hidden(&p));
    p.session.step(&[Event::Source { slot: linked, generation: revision, value: input(&"g1".into()) }]).unwrap();
    assert!(hidden(&p));
    p.session
        .step(&[
            Event::Source { slot: linked, generation: revision, value: input(&"".into()) },
            Event::Source { slot, generation, value: input(&peers(2)) },
        ])
        .unwrap();
    assert!(hidden(&p));
}

#[test]
fn change_runs_only_for_new_source_values() {
    let source = r#"import probe
state v = 0 from probe.watch()
state other = 0
state log = []
on change(name) { log.append(name) }
Text("\(v)")"#;
    let libraries = language::declared(&[
        r#"{"name":"probe","summary":"test","functions":[{"name":"watch","kind":"source","access":"public"}]}"#,
    ]);
    let options = loom_compiler::Options { trust: loom_compiler::Trust::Untrusted, ..language::options(&libraries) };
    let document = loom_compiler::compile(source, &options).unwrap().document;
    let calls = [binding("probe.watch", Kind::Source, Trust::Untrusted, [0, 0])];
    let mut p = Page::open(&document, Trust::Untrusted, &[], &calls, Default::default());
    let (slot, generation, _) = subscription(&p, "probe.watch");
    let update = |value| Event::Source { slot, generation, value: loom_runtime::session::Input::Int(value) };
    p.session.step(&[update(0)]).unwrap();
    assert_eq!(p.value("log"), Value::list(vec![]));
    p.session.step(&[update(1), update(1)]).unwrap();
    p.set("other", 5);
    p.set("v", 9);
    assert_eq!(p.value("log"), list(["v"]));
}

#[test]
fn search_filters_and_keys_act_or_pass() {
    let mut p = table();
    let (slot, generation, _) = subscription(&p, "probe.peers");
    let (linked, revision, _) = subscription(&p, "probe.linked");
    p.session.step(&[Event::Source { slot, generation, value: input(&peers(6)) }]).unwrap();
    let rows = |p: &Page| {
        p.session
            .instances()
            .iter()
            .enumerate()
            .filter(|(_, v)| v.kind != NodeKind::ForEach as u8)
            .filter_map(|(i, _)| p.property(i, PropKey::Id))
            .map(|v| v.text())
            .filter(|s| s.starts_with('p'))
            .collect::<Vec<_>>()
    };
    assert_eq!(rows(&p).len(), 6);
    p.handle("key", &["search".into()]);
    assert_eq!(p.value("searching"), true.into());
    assert!(p.performed().is_empty());
    p.handle("search", &["g".into()]);
    assert_eq!(rows(&p), ["p2"]);
    p.handle("key", &["return".into()]);
    assert_eq!(p.performed(), [("probe.setup".into(), vec!["p2".into()])]);
    p.handle("search", &["".into()]);
    for key in ["return", "delete"] {
        p.handle("key", &[key.into()]);
        assert_eq!(p.performed(), [("ui.pass".into(), vec![])]);
    }
    p.session.step(&[Event::Source { slot: linked, generation: revision, value: input(&"g1".into()) }]).unwrap();
    p.handle("key", &["delete".into()]);
    assert_eq!(p.performed(), [("probe.unlink".into(), vec!["g1".into()])]);
    p.handle("key", &["search".into()]);
    assert_eq!(p.value("searching"), true.into());
    assert!(p.performed().is_empty());
    p.handle("rightButton", &[]);
    assert_eq!(p.value("searching"), false.into());
}
