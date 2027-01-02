use super::*;
use language::{input, record};
use loom_compiler::language::Fields;

fn signup(locked: bool, error: Value) -> Page {
    let s = screen("AuthUI", "auth.signup");
    assert_eq!(s.document.meta.get("analytics"), Some(&"auth.signup".into()));
    let calls = bindings(
        &s,
        &[
            "auth.step",
            "auth.submitSignup",
            "auth.removeSignupPhoto",
            "auth.pickSignupPhoto",
            "ui.shake",
            "ui.menu",
            "auth.clearError",
            "ui.focus",
            "ui.pass",
        ],
    );
    let mut p = Page::open(&s.document, Trust::App, &[], &calls, Default::default());
    let (slot, generation, args) = subscription(&p, "auth.step");
    assert_eq!(args, ["signup".into()]);
    let data = record([("ready", true.into()), ("locked", locked.into()), ("error", error)]);
    p.session.step(&[Event::Source { slot, generation, value: input(&data) }]).unwrap();
    assert!(p.performed().is_empty());
    p
}

fn photo(p: &Page, expected: &str) {
    assert_eq!(p.property(p.find("photoImage").unwrap(), PropKey::Image), Some(expected.into()));
}

fn menu(p: &Page, ids: &[&str]) {
    let calls = p.performed();
    assert_eq!(calls.len(), 1);
    assert_eq!(calls[0].0, "ui.menu");
    assert_eq!(calls[0].1[0], "photoAction".into());
    let items = calls[0].1[1].as_list().unwrap();
    assert_eq!(
        items.iter().map(|v| if v.field("separator") == &Value::from(true) { "-" } else { v.string("id").unwrap() }).collect::<Vec<_>>(),
        ids
    );
}

#[test]
fn select_remove_and_ignore_late_photo() {
    let mut p = signup(false, Value::Null);
    photo(&p, "");
    p.tap("photo");
    menu(&p, &["select"]);
    p.handle("photoAction", &["select".into()]);
    assert_eq!(p.performed(), [("auth.pickSignupPhoto".into(), vec!["photoPicked".into()])]);
    assert!(p.session.has_handler("photoPicked"));
    p.handle("photoPicked", &["/tmp/me.jpg".into(), "".into()]);
    photo(&p, "");
    p.handle("photoPicked", &["/tmp/me.jpg".into(), "picked:example".into()]);
    photo(&p, "picked:example");
    p.act("photo", PropKey::OnMenu, &[]);
    menu(&p, &["select", "-", "remove"]);
    p.handle("photoAction", &["remove".into()]);
    assert_eq!(p.performed(), [("auth.removeSignupPhoto".into(), vec![])]);
    p.handle("photoPicked", &["/tmp/me.jpg".into(), "picked:late".into()]);
    photo(&p, "");
}

fn submitted(p: &Page, first: &str, last: &str, path: &str) {
    assert_eq!(p.performed(), [("auth.submitSignup".into(), vec![first.into(), last.into(), path.into()])]);
}

#[test]
fn next_sends_names_and_photo() {
    let mut p = signup(false, Value::Null);
    type_text(&mut p, "first", "Ann");
    type_text(&mut p, "last", "Lee");
    p.tap("next");
    submitted(&p, "Ann", "Lee", "");
    p.handle("photoPicked", &["/tmp/me.jpg".into(), "".into()]);
    p.tap("next");
    submitted(&p, "Ann", "Lee", "/tmp/me.jpg");
}

#[test]
fn empty_shakes_last_name_alone_submits() {
    let mut p = signup(false, Value::Null);
    p.tap("next");
    assert_eq!(p.performed(), [("ui.shake".into(), vec!["first".into()]), ("ui.focus".into(), vec!["first".into()])]);
    type_text(&mut p, "last", "Lee");
    p.tap("next");
    submitted(&p, "Lee", "", "");
}

#[test]
fn locked_ignores_next() {
    for locked in [true, false] {
        let mut p = signup(locked, Value::Null);
        assert_eq!(p.property(p.find("next").unwrap(), PropKey::Disabled), Some(locked.into()));
        if locked {
            type_text(&mut p, "first", "Ann");
            p.tap("next");
            assert!(p.performed().is_empty());
        }
    }
}

#[test]
fn every_error_has_text_without_shake() {
    for (kind, text) in [
        ("limitExceeded", "Login.FloodWait"),
        ("codeExpired", "PHONE_CODE_EXPIRED"),
        ("invalidFirstName", "Login.InvalidFirstNameError"),
        ("invalidLastName", "Login.InvalidLastNameError"),
        ("generic", "UnknownError"),
    ] {
        let p = signup(false, kind.into());
        assert!(p.texts().contains(&text.to_string()), "{kind}");
    }
}

#[test]
fn empty_placeholders_and_typed_name() {
    let mut p = signup(false, Value::Null);
    for (id, key) in [("first", "Contacts.FirstName.Placeholder"), ("last", "Contacts.LastName.Placeholder")] {
        assert_eq!(p.property(p.find(id).unwrap(), PropKey::Placeholder), Some(key.into()));
    }
    type_text(&mut p, "first", "Ann");
    assert_eq!(p.property(p.find("first").unwrap(), PropKey::Binding), Some("Ann".into()));
    assert!(!p.texts().contains(&"Login.New.Register.Footer".to_string()));
}

#[test]
fn return_submits_signup() {
    let mut p = signup(false, Value::Null);
    p.handle("fieldKey", &["return".into(), "first".into(), false.into()]);
    assert_eq!(p.performed(), [("ui.shake".into(), vec!["first".into()]), ("ui.focus".into(), vec!["first".into()])]);
    type_text(&mut p, "first", "Ann");
    type_text(&mut p, "last", "Lee");
    p.handle("fieldKey", &["return".into(), "last".into(), false.into()]);
    submitted(&p, "Ann", "Lee", "");
}
