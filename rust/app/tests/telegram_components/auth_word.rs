use super::*;
use language::{input, record};
fn data(kind: &str, hint: Value, locked: bool, error: &str, revision: i64) -> Value {
    record([
        ("ready", true.into()),
        ("locked", locked.into()),
        ("error", error.into()),
        ("errorRevision", revision.into()),
        ("kind", kind.into()),
        ("startsWith", hint),
        ("number", "+1 555 123 4567".into()),
    ])
}

fn word() -> Value {
    data("word", Value::Null, false, "", 0)
}

fn open(initial: Value) -> (Page, SlotId, u64) {
    let s = screen("AuthUI", "auth.word");
    assert_eq!(s.document.meta.get("analytics"), Some(&"auth.word".into()));
    assert_eq!(s.document.meta.get("acceptsFocus"), Some(&false.into()));
    let calls = bindings(
        &s,
        &["auth.step", "auth.submitSecret", "auth.checkWord", "auth.resendCode", "ui.shakeWhole", "ui.focus", "ui.pass"],
    );
    let mut p = Page::open(&s.document, Trust::App, &[], &calls, Default::default());
    let (slot, generation, args) = subscription(&p, "auth.step");
    assert_eq!(args, ["word".into()]);
    p.session.step(&[Event::Source { slot, generation, value: input(&initial) }]).unwrap();
    (p, slot, generation)
}

#[test]
fn next_and_return_submit_without_the_word() {
    let (mut p, _, _) = open(word());
    let field = p.find("word").unwrap();
    assert_eq!(p.property(field, PropKey::SecretField), Some("auth.word".into()));
    let props = p.session.instances()[field].properties.slice(p.session.properties()).unwrap();
    assert!(props.iter().all(|v| v.binding.is_none() && !(v.key == PropKey::OnTap as u16 && v.action.is_some())));
    assert!(!p.has_slot("word"));
    p.tap("next");
    assert_eq!(p.performed(), [("auth.submitSecret".into(), vec!["word".into()])]);
    p.handle("fieldKey", &["return".into(), "word".into(), false.into()]);
    assert_eq!(p.performed(), [("auth.submitSecret".into(), vec!["word".into()])]);
}

#[test]
fn lock_disables_field_and_next() {
    let (mut p, slot, generation) = open(word());
    p.session.step(&[Event::Source { slot, generation, value: input(&data("word", Value::Null, true, "", 0)) }]).unwrap();
    for id in ["next", "word"] {
        assert_eq!(p.property(p.find(id).unwrap(), PropKey::Disabled), Some(true.into()));
    }
    let (p, _, _) = open(word());
    assert_eq!(p.property(p.find("next").unwrap(), PropKey::Disabled), Some(false.into()));
}

#[test]
fn every_edit_checks_beginning() {
    let (mut p, _, _) = open(data("word", "app".into(), false, "", 0));
    for len in [2, 5, 0] {
        p.act("word", PropKey::OnChange, &[record([("kind", "type".into()), ("length", len.into())])]);
        assert_eq!(p.performed(), [("auth.checkWord".into(), vec![])]);
    }
}

#[test]
fn word_and_phrase_labels_and_field_layout() {
    let (p, _, _) = open(word());
    assert!(p.texts().contains(&"Login.EnterWordTitle".into()));
    assert_eq!(p.property(p.find("info").unwrap(), PropKey::Text), Some("Login.EnterWordText".into()));
    let i = p.find("word").unwrap();
    assert_eq!(p.property(i, PropKey::Placeholder), Some("Login.EnterWordPlaceholder".into()));
    assert_eq!(p.property(i, PropKey::Rich), Some(record([("plainGrowing", true.into())])));
    let s = screen("AuthUI", "auth.word");
    let calls = bindings(
        &s,
        &["auth.step", "auth.submitSecret", "auth.checkWord", "auth.resendCode", "ui.shakeWhole", "ui.focus", "ui.pass"],
    );
    let v = View::open(&s.document, &[("data", word())], Opening { size: [380., 550.], ..CHAT }, &calls, Default::default());
    let [_, _, w, h] = v.frame(v.named("wordBox"));
    assert_eq!(v.frame(v.named("word")), [20., 0., w - 40., h]);
    assert_eq!(v.value_of("underline", PropKey::AboveNatives), Some(true.into()));
    assert_eq!(v.value_of("underline", PropKey::Background), Some("separator".into()));
    let (p, _, _) = open(data("phrase", "the".into(), false, "", 0));
    assert!(p.texts().contains(&"Login.EnterPhraseTitle".into()));
    assert_eq!(p.property(p.find("info").unwrap(), PropKey::Text), Some("Login.EnterPhraseBeginningText".into()));
    assert_eq!(p.property(p.find("word").unwrap(), PropKey::Placeholder), Some("Login.EnterPhrasePlaceholder".into()));
}

#[test]
fn every_error_shakes_and_has_text() {
    for (kind, text) in [
        ("limitExceeded", "Login.FloodWait"),
        ("invalidCode", "Login.WrongPhraseError"),
        ("codeExpired", "PHONE_CODE_EXPIRED"),
        ("invalidEmailToken", "UnknownError"),
        ("invalidEmailAddress", "Email.EmailNotAllowedError"),
        ("generic", "UnknownError"),
    ] {
        let (mut p, slot, generation) = open(word());
        p.session.step(&[Event::Source { slot, generation, value: input(&data("word", Value::Null, false, kind, 1)) }]).unwrap();
        assert!(p.texts().contains(&text.to_string()), "{kind}");
        assert_eq!(p.performed(), [("ui.shakeWhole".into(), vec!["wordBox".into()])]);
        assert_eq!(p.property(p.find("underline").unwrap(), PropKey::Background), Some("red".into()));
    }
}

#[test]
fn repeated_error_shakes_again() {
    let (mut p, slot, generation) = open(data("word", Value::Null, false, "invalidCode", 1));
    assert_eq!(p.performed(), [("ui.shakeWhole".into(), vec!["wordBox".into()])]);
    p.session
        .step(&[Event::Source { slot, generation, value: input(&data("word", Value::Null, true, "invalidCode", 2)) }])
        .unwrap();
    assert_eq!(p.performed(), [("ui.shakeWhole".into(), vec!["wordBox".into()])]);
}
