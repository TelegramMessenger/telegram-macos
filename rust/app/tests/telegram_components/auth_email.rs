use super::*;
use language::{input, record};

fn data(locked: bool, error: &str, revision: i64) -> Value {
    record([("ready", true.into()), ("locked", locked.into()), ("error", error.into()), ("errorRevision", revision.into())])
}
fn open(initial: Value) -> (Page, SlotId, u64) {
    let s = screen("AuthUI", "auth.emailsetup");
    assert_eq!(s.document.meta.get("analytics"), Some(&"auth.email_setup".into()));
    assert_eq!(s.document.meta.get("ready"), Some(&"data".into()));
    assert_eq!(s.document.meta.get("acceptsFocus"), Some(&false.into()));
    let calls = bindings(&s, &["auth.step", "auth.submitEmail", "auth.clearError", "ui.shakeWhole", "ui.focus"]);
    let mut p = Page::open(&s.document, Trust::App, &[], &calls, Default::default());
    let (slot, generation, args) = subscription(&p, "auth.step");
    assert_eq!(args, ["emailSetup".into()]);
    p.session.step(&[Event::Source { slot, generation, value: input(&initial) }]).unwrap();
    (p, slot, generation)
}

fn edit(p: &mut Page, text: &str) {
    type_text(p, "email", text);
    assert_eq!(p.performed(), [("auth.clearError".into(), vec!["emailSetup".into()])]);
}
fn shook(p: &Page) {
    assert_eq!(p.performed(), [("ui.shakeWhole".into(), vec!["emailBox".into()])]);
}

#[test]
fn return_submits_email() {
    let (mut p, _, _) = open(data(false, "", 0));
    edit(&mut p, "me@example.com");
    p.tap("email");
    assert_eq!(p.performed(), [("auth.submitEmail".into(), vec!["me@example.com".into()])]);
}

#[test]
fn empty_and_missing_at_shake() {
    let (mut p, _, _) = open(data(false, "", 0));
    p.tap("next");
    shook(&p);
    edit(&mut p, "example.com");
    p.tap("next");
    shook(&p);
}

#[test]
fn locked_ignores_next_and_return() {
    let (mut p, slot, generation) = open(data(false, "", 0));
    edit(&mut p, "me@example.com");
    p.session.step(&[Event::Source { slot, generation, value: input(&data(true, "", 0)) }]).unwrap();
    assert_eq!(p.property(p.find("email").unwrap(), PropKey::Disabled), Some(true.into()));
    for id in ["next", "email"] {
        p.tap(id);
        assert!(p.performed().is_empty());
    }
}

#[test]
fn each_revision_shakes_and_text_survives_fade() {
    let (mut p, slot, generation) = open(data(false, "", 0));
    for update in [data(false, "invalidEmail", 1), data(true, "invalidEmail", 2)] {
        p.session.step(&[Event::Source { slot, generation, value: input(&update) }]).unwrap();
        shook(&p);
    }
    assert!(p.texts().contains(&"Email.InvalidEmailError".into()));
    p.session.step(&[Event::Source { slot, generation, value: input(&data(false, "", 0)) }]).unwrap();
    assert!(!p.performed().iter().any(|a| a.0 == "ui.shakeWhole"));
    assert!(p.texts().contains(&"Email.InvalidEmailError".into()));
    p.session.step(&[Event::Source { slot, generation, value: input(&data(false, "limitExceeded", 3)) }]).unwrap();
    shook(&p);
    assert!(p.texts().contains(&"Login.FloodWait".into()));
}

#[test]
fn every_error_kind_has_text() {
    for (kind, text) in [
        ("limitExceeded", "Login.FloodWait"),
        ("invalidEmail", "Email.InvalidEmailError"),
        ("emailNotAllowed", "Email.EmailNotAllowedError"),
        ("codeExpired", "PHONE_CODE_EXPIRED"),
        ("generic", "UnknownError"),
        ("timeout", "Email.NetworkError"),
    ] {
        let (p, _, _) = open(data(false, kind, 1));
        assert!(p.texts().contains(&text.to_string()), "{kind}");
    }
}

#[test]
fn next_disabled_only_while_locked() {
    for locked in [false, true] {
        let (p, _, _) = open(data(locked, "", 0));
        assert_eq!(p.property(p.find("next").unwrap(), PropKey::Disabled), Some(locked.into()));
    }
}

#[test]
fn next_trims_email_only_on_submission() {
    let initial = data(false, "", 0);
    let (mut p, _, _) = open(initial.clone());
    let s = screen("AuthUI", "auth.emailsetup");
    let calls = bindings(&s, &["auth.step", "auth.submitEmail", "auth.clearError", "ui.shakeWhole", "ui.focus"]);
    let view = View::open(&s.document, &[("data", initial)], Opening { size: [380., 600.], ..CHAT }, &calls, Default::default());
    assert_eq!(view.frame(view.named("email")), [10., 10., 260., 18.]);
    assert_eq!(view.value_of("email", PropKey::Placeholder), Some("AuthEmailSetup.Placeholder".into()));
    let address = "  me@example.com ";
    edit(&mut p, address);
    assert_eq!(p.property(p.find("email").unwrap(), PropKey::Binding), Some(address.into()));
    p.tap("next");
    assert_eq!(p.performed(), [("auth.submitEmail".into(), vec!["me@example.com".into()])]);
}
