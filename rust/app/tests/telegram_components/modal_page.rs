use super::*;
use language::{binding, record};
use loom_compiler::{Trust as Access, language::Fields};

const ROOT: &str = r#"
meta presentation = "modal"
meta button = "Modal.Done"

import ui

state provider = "openai"
state connected = ""

on open() { ui.push("test.key", ["provider": provider, "attempt": 1], "keyDone") }
on keyDone(name) { if name != "" { connected = name; ui.done(true) } }

Screen { Card { LinkRow(title: connected, id: "connected") } }
"#;

const PAGE: &str = r#"
title "Agent.ProviderController.APIKey"

import ui

state provider = ""
state attempt = 0
state key = ""

on primary() { ui.done(provider + ":" + key) }

Screen { Card { InputRow(text: $key, id: "key", placeholder: "Key") } }
"#;

fn modal(source: &str, state: &[(&str, Value)]) -> Page {
    let env = ui_environment();
    let options = loom_compiler::Options { prelude: env.prelude.as_ref(), ..language::options(&env.libraries) };
    let doc = loom_compiler::compile(source.trim(), &options).unwrap().document;
    let calls = [binding("ui.push", Kind::Action, Trust::App, [3, 3]), binding("ui.done", Kind::Action, Trust::App, [0, 1])];
    Page::open(&doc, Trust::App, state, &calls, Default::default())
}

#[test]
fn push_carries_screen_state_and_reply_event() {
    let mut p = modal(ROOT, &[]);
    p.handle("open", &[]);
    let state = record([("provider", "openai".into()), ("attempt", 1.into())]);
    assert_eq!(p.performed(), [("ui.push".into(), vec!["test.key".into(), state, "keyDone".into()])]);
}

#[test]
fn page_result_runs_root_handler() {
    let mut root = modal(ROOT, &[]);
    let mut page = modal(PAGE, &[("provider", "openai".into()), ("attempt", 1.into())]);
    page.set("key", "sk-1");
    page.handle("primary", &[]);
    let calls = page.performed();
    assert_eq!(calls, [("ui.done".into(), vec!["openai:sk-1".into()])]);
    root.handle("keyDone", &calls[0].1);
    assert_eq!(root.value("connected"), "openai:sk-1".into());
    assert_eq!(root.performed(), [("ui.done".into(), vec![true.into()])]);
}

#[test]
fn empty_reply_keeps_root_open() {
    let mut p = modal(ROOT, &[]);
    assert!(p.session.has_handler("keyDone"));
    p.handle("keyDone", &["".into()]);
    assert!(p.performed().is_empty());
    assert_eq!(p.value("connected"), "".into());
}

#[test]
fn push_needs_app_trust() {
    let env = ui_environment();
    let options =
        loom_compiler::Options { trust: Access::User, prelude: env.prelude.as_ref(), ..language::options(&env.libraries) };
    let error = loom_compiler::compile(ROOT.trim(), &options).err().unwrap();
    assert!(error.message.contains("ui.push"), "{error}");
}

#[test]
fn push_is_declared() {
    let env = ui_environment();
    assert_eq!(env.libraries.function("ui.push").unwrap().parameters, ["screen", "state", "event"]);
}

#[test]
fn gradient_stops_stay_finite_and_monotonic_across_heights() {
    for height in [0, 40, 100, 400] {
        let source = format!("ModalPage(height: {height}, title: \"Title\", accept: \"OK\") {{\n    Text(\"Body\")\n}}");
        let p = modal(&source, &[]);
        let mut stops = Vec::new();
        for i in 0..p.session.instances().len() {
            if let Some(g) = p.property(i, PropKey::Gradient) {
                if let Some(items) = g.field("stops").as_list() {
                    stops.extend(items.iter().map(|v| v.as_double().unwrap()));
                }
            }
        }
        assert_eq!(stops.len(), 4);
        assert!(stops.iter().all(|v| v.is_finite() && (0.0..=1.0).contains(v)));
        assert!(stops.windows(2).all(|w| w[0] <= w[1]));
        if height == 400 {
            for (v, expected) in stops.iter().zip([0., 56. / 400., 1. - 60. / 400., 1.]) {
                assert!((v - expected).abs() <= 1e-9);
            }
        }
    }
}
