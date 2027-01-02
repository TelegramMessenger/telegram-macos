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
