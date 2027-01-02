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

fn chrome(options: &str) -> View {
    let source = format!(r#"state active = false
ModalPage(height: 276, title: "Title", accept: "OK", glass: false{options}) {{
    VStack(spacing: 0) {{ Rect().frame(height: 276).fillWidth().onTap {{ emit("content") }}.id("content") }}
}}.frame(width: 360, height: 276)"#);
    component_view("", &source, &[], [360., 276.], false)
}

fn check_click(view: &mut View, x: f64, y: f64, expected: &[&str]) {
    use loom_runtime::controls::{Point, batch::{Input, TimedInput}};
    let point = Point { x, y };
    assert!(view.page.control_hit(point).unwrap().is_some());
    let mut emitted = Vec::new();
    for event in [
        Input::ClickPress { point, clicks: 1 },
        Input::Release { point, window_local: None, cancelled: false },
    ] {
        let input = TimedInput { time: view.surface.now, event };
        view.page.step_inputs(&[], &[input], view.surface, &mut view.letters, |_, _, _| Default::default()).unwrap();
        for effect in view.session().effects() {
            if let Effect::Emit { name, .. } = effect {
                emitted.push(view.session().values().string(*name).unwrap().to_owned());
            }
        }
    }
    assert_eq!(emitted, expected, "at ({x}, {y})");
}

#[test]
fn chrome_buttons_emit_their_events() {
    let mut view = chrome(r#", cancel: "Cancel", buttons: "glass", rightText: "Edit""#);
    check_click(&mut view, 28., 28., &["close"]);
    check_click(&mut view, 330., 28., &["right"]);
    check_click(&mut view, 60., 246., &["cancel"]);
    check_click(&mut view, 300., 246., &["done"]);
    check_click(&mut view, 180., 140., &["content"]);
    let mut extra = chrome(r#", extraImage: "x""#);
    check_click(&mut extra, 320., 236., &["extra"]);
    check_click(&mut extra, 100., 236., &["done"]);
}

#[test]
fn chrome_bars_swallow_clicks_unless_eventless() {
    let mut view = chrome("");
    let mut eventless = chrome(", eventless: true");
    for y in [50., 270.] {
        check_click(&mut view, 180., y, &[]);
        check_click(&mut eventless, 180., y, &["content"]);
    }
}

#[test]
fn chrome_accept_states() {
    let mut loading = chrome(", loading: true");
    assert_eq!(loading.all(loom_runtime::layout::tree::Kind::InfiniteProgress).len(), 1);
    check_click(&mut loading, 180., 236., &[]);
    let hidden = chrome(", acceptHidden: true");
    let label = |v: &View, text: &str| {
        v.session().instances().iter().enumerate().rfind(|(i, node)| {
            node.kind == NodeKind::Text as u8 && v.property(*i, PropKey::Text) == Some(text.into())
        }).map(|(i, _)| i as u32)
    };
    assert!(label(&hidden, "OK").is_none());
    let mut left = chrome(r#", cancel: "No", buttons: "plain", cancelLeft: true"#);
    let cancel = label(&left, "No").unwrap();
    assert!((left.page.inspected_frame(cancel).unwrap().x - 20.).abs() <= 0.5);
}
