use super::*;
use language::{list, record};
use loom_runtime::environment::Environment;

fn website() -> Page {
    let s = screen("WebAppUI", "webapp.website");
    let calls = bindings(&s, &["ui.publish", "ui.copy", "messages.authorizeLink", "ui.done"]);
    let env = Environment::new(
        &[
            ("WebBrowser.OpenMainPage", "Open Main Page"),
            ("Modal.CopyLink", "Copy Link"),
            ("WebApp.Reload", "Reload Page"),
            ("Share.Link.Copied", "Copied to Clipboard"),
        ],
        &[],
    )
    .unwrap();
    Page::open(&s.document, Trust::App, &[("source", "page".into())], &calls, env)
}
fn state(loaded: bool) -> Value {
    let history = |name: &str, url: &str| {
        if loaded { list([record([("title", name.into()), ("url", url.into())])]) } else { Value::list(vec![]) }
    };
    record([
        ("title", if loaded { "Documentation" } else { "example.ton" }.into()),
        ("url", if loaded { "tonsite://example.ton/docs" } else { "tonsite://example.ton" }.into()),
        ("mainPage", if loaded { "tonsite://example.ton" } else { "" }.into()),
        ("estimatedProgress", if loaded { 1. } else { 0. }.into()),
        ("isSecure", loaded.into()),
        ("canGoBack", loaded.into()),
        ("canGoForward", loaded.into()),
        ("backList", history("Home", "tonsite://example.ton")),
        ("forwardList", history("FAQ", "tonsite://example.ton/faq")),
        ("error", "".into()),
    ])
}

fn publish(message: Value) -> (String, Vec<Value>) {
    ("ui.publish".into(), vec![message])
}

#[test]
fn navigation_and_history() {
    let mut p = website();
    p.set("page", state(true));
    for name in ["back", "forward", "reload", "stop"] {
        p.handle(name, &[]);
        assert_eq!(p.performed(), [publish(list([name.into(), Value::Null]))]);
    }
    p.handle("address", &["example.ton/path".into()]);
    assert_eq!(p.performed(), [publish(list(["address", "example.ton/path"]))]);
    for (forward, index, command) in [(false, 0, "backHistory"), (true, 1, "forwardHistory")] {
        p.handle("history", &[forward.into(), index.into()]);
        assert_eq!(p.performed(), [publish(list([Value::from(command), index.into()]))]);
    }
}

#[test]
fn escape_and_web_close_navigate_or_finish() {
    let mut p = website();
    p.set("page", state(true));
    for name in ["escape", "webClosed"] {
        p.handle(name, &[]);
        assert_eq!(p.performed(), [publish(list(["back".into(), Value::Null]))]);
    }
    assert!(!p.session.has_handler("key"));
    p.handle("key", &["tab".into()]);
    assert!(p.performed().is_empty());
    p.set("page", state(false));
    for name in ["escape", "webClosed"] {
        p.handle(name, &[]);
        assert_eq!(p.performed(), [("ui.done".into(), vec![])]);
    }
}

#[test]
fn agent_close_and_file_fullscreen_ignore_history() {
    let mut p = website();
    p.set("page", state(true));
    p.handle("agentClose", &[]);
    assert_eq!(p.performed(), [("ui.done".into(), vec![])]);
    p.handle("fileLoaded", &[]);
    assert_eq!(p.performed(), [publish(list(["fullscreen"]))]);
    p.handle("fullscreenExited", &[]);
    assert_eq!(p.performed(), [("ui.done".into(), vec![])]);
}

#[test]
fn popups_follow_browser_policy() {
    let mut p = website();
    for url in ["tonsite://example.ton", "https://example.com", "tg://resolve?domain=telegram"] {
        p.handle("popup", &[url.into()]);
        assert_eq!(p.performed(), [publish(list(["popup", url]))]);
    }
}

#[test]
fn oauth_acknowledges_and_submits_only_present_request() {
    let mut p = website();
    let supported = publish(list(["reply".into(), "oauth_supported".into(), Value::Null]));
    for _ in 0..2 {
        p.handle("oauthRequest", &["".into()]);
        assert_eq!(p.performed(), std::slice::from_ref(&supported));
    }
    p.handle("oauthRequest", &["request".into()]);
    assert_eq!(p.performed(), [supported, ("messages.authorizeLink".into(), vec!["page".into(), "request".into()])]);
    assert!(!p.session.has_handler("unknownWebEvent"));
}

#[test]
fn oauth_result_with_and_without_url() {
    let mut p = website();
    let url = Value::from("https://example.com/authorized");
    for (accepted, link) in [(true, url.clone()), (true, Value::Null), (false, url)] {
        p.handle("oauthResult", &[accepted.into(), link.clone()]);
        let result = if accepted { "oauth_result_confirmed" } else { "oauth_result_failed" };
        assert_eq!(p.performed(), [publish(list(["reply".into(), result.into(), if accepted { link } else { Value::Null }]))]);
    }
}

fn failure() -> Value {
    record([
        ("title", "example.ton".into()),
        ("url", "tonsite://example.ton/unavailable".into()),
        ("mainPage", "tonsite://example.ton".into()),
        ("estimatedProgress", 0.2.into()),
        ("isSecure", false.into()),
        ("canGoBack", true.into()),
        ("canGoForward", false.into()),
        ("backList", Value::list(vec![])),
        ("forwardList", Value::list(vec![])),
        ("error", "generic".into()),
    ])
}

#[test]
fn appearance_loads_once_and_navigation_keeps_one_full_page_view() {
    let s = screen("WebAppUI", "webapp.website");
    assert_eq!(s.document.meta.get("analytics"), Some(&"browser.tonsite".into()));
    assert_eq!(s.document.meta.get("background"), Some(&"clear".into()));
    assert!(s.document.meta.get("presentation").is_none());
    let calls = bindings(&s, &["ui.publish", "ui.copy", "messages.authorizeLink", "ui.done"]);
    let mut view = View::open(&s.document, &[("source", "page".into())], Opening { size: [400., 600.], ..CHAT }, &calls, Default::default());
    let media = view.named("website");
    let identity = view.identity(media);
    assert_eq!(view.all(loom_runtime::layout::tree::Kind::Media), [media]);
    assert_eq!(view.value_of("website", PropKey::Image), Some("website:page".into()));
    assert_eq!(view.frame(media), [0., 0., 400., 600.]);
    assert!(view.session().has_handler("appear"));
    assert!(!view.session().has_handler("reappear"));
    view.page.with_session(|session| session.step(&[Event::Handler("appear", &[])])).unwrap();
    let session = view.session();
    let mut actions = session.effects().iter().filter_map(|effect| match effect {
        Effect::Action { function, args, .. } => Some((*function, args.as_slice())),
        _ => None,
    });
    let (function, args) = actions.next().unwrap();
    assert!(actions.next().is_none());
    let doc = session.document();
    assert_eq!(doc.constants.string(doc.functions[function as usize]), Some("ui.publish"));
    assert_eq!(args.len(), 1);
    assert_eq!(language::read(session.values(), args[0]), list(["load"]));
    view.page.with_session(|session| session.step(&[Event::Handler("reappear", &[])])).unwrap();
    assert!(!view.session().effects().iter().any(|e| matches!(e, Effect::Action { .. })));
    for page in [state(false), state(true), failure(), state(true)] {
        view.change("page", page.clone());
        assert_eq!(view.value("page"), page);
        assert_eq!(view.identity(view.named("website")), identity);
    }
}

#[test]
fn menu_home_depends_on_subpage_and_copy_uses_the_url_of_the_opened_menu() {
    let mut p = website();
    assert!(p.session.has_handler("menuRequested") && p.session.has_handler("menuPicked"));
    let item = |id: &str, title: &str, icon: &str| record([("id", id.into()), ("title", title.into()), ("icon", icon.into())]);
    let home = item("home", "Open Main Page", "menu_folder_home");
    let copy = item("copy", "Copy Link", "menu_copy");
    let reload = item("reload", "Reload Page", "menu_reload");
    p.set("page", state(false));
    p.handle("menuRequested", &[]);
    assert_eq!(p.value("menu"), list([copy.clone(), reload.clone()]));
    p.handle("menuPicked", &["home".into()]);
    assert!(p.performed().is_empty());
    p.set("page", state(true));
    p.handle("menuRequested", &[]);
    assert_eq!(p.value("menu"), list([home, copy, reload]));
    p.set("page", failure());
    for (id, expected) in [
        ("home", publish(list(["address", "tonsite://example.ton"]))),
        ("copy", ("ui.copy".into(), vec!["tonsite://example.ton/docs".into(), "Copied to Clipboard".into()])),
        ("reload", publish(list(["reload".into(), Value::Null]))),
    ] {
        assert!(p.value("menu").as_list().unwrap().iter().any(|entry| entry.as_record().unwrap().get("id") == Some(&id.into())));
        p.handle("menuPicked", &[id.into()]);
        assert_eq!(p.performed(), [expected]);
    }
    assert_eq!(p.value("page"), failure());
}
