use super::*;
use language::{input, list, record};

fn key(id: &str, name: &str, emoji: Value) -> Value {
    record([("id", id.into()), ("name", name.into()), ("date", "Oct 27, 2024 at 3:00 PM".into()), ("emojiId", emoji)])
}

fn open(items: Vec<Value>) -> (Page, SlotId, u64) {
    let s = screen("SettingsUI", "settings.privacy.passkeys");
    for (key, value) in [("button", "Passkeys.CreatePasskey"), ("buttonEnabled", "createEnabled"), ("returnKey", "primary")] {
        assert_eq!(s.document.meta.get(key), Some(&value.into()));
    }
    let calls = bindings(
        &s,
        &[
            "passkeys.initial",
            "account.config",
            "passkeys.create",
            "passkeys.delete",
            "ui.menu",
            "ui.confirm",
            "ui.info",
            "ui.done",
        ],
    );
    let mut env = loom_tools::runner::menus::environment(&[]).unwrap();
    env.eager_rows = true;
    let mut p = Page::open(&s.document, Trust::App, &[], &calls, env);
    let (slot, generation, args) = subscription(&p, "account.config");
    assert_eq!(args, ["passkeys_account_passkeys_max".into()]);
    let (initial, first, _) = subscription(&p, "passkeys.initial");
    p.session
        .step(&[
            Event::Source { slot: initial, generation: first, value: input(&Value::list(items)) },
            Event::Source { slot, generation, value: input(&Value::Null) },
        ])
        .unwrap();
    (p, slot, generation)
}

fn creation(p: &mut Page, attempt: i64, status: &str, passkey: Value) {
    p.handle("primary", &[]);
    let (slot, generation, args) = subscription(p, "passkeys.create");
    assert_eq!(args, [attempt.into()]);
    if status == "created" && attempt == 1 {
        p.handle("primary", &[]);
        assert!(!p.session.effects().iter().any(|e| matches!(e, Effect::Subscribe { .. })));
        assert_eq!(p.value("createEnabled"), false.into());
    }
    let result = record([("attempt", attempt.into()), ("status", status.into()), ("passkey", passkey)]);
    p.session.step(&[Event::Source { slot, generation, value: input(&result) }]).unwrap();
    assert_eq!(p.value("createEnabled"), true.into());
}

fn cards(p: &Page) -> usize {
    (0..p.session.instances().len()).filter(|&i| p.property(i, PropKey::Background) == Some("card".into())).count()
}

#[test]
fn creation_populates_and_replaces_existing_id() {
    let (mut p, _, _) = open(vec![]);
    assert_eq!(p.property(p.kinds(NodeKind::Media)[0], PropKey::Height), Some(100.into()));
    assert_eq!(cards(&p), 0);
    let original = key("mac", "MacBook Pro", 123.into());
    creation(&mut p, 1, "created", original.clone());
    assert!(p.performed().is_empty());
    let media = p.kinds(NodeKind::Media);
    assert_eq!(
        media.iter().map(|&i| p.property(i, PropKey::Image).unwrap().text()).collect::<Vec<_>>(),
        ["frames:app.keychain:once:end=first", "emoji:123"]
    );
    assert_eq!(media.iter().map(|&i| p.property(i, PropKey::Height).unwrap()).collect::<Vec<Value>>(), [80.into(), 30.into()]);
    assert_eq!(cards(&p), 1);
    assert_eq!(p.value("items"), list([original]));
    let updated = key("mac", "MacBook Air", Value::Null);
    creation(&mut p, 2, "created", updated.clone());
    assert_eq!(p.value("items"), list([updated]));
    assert!(p.performed().is_empty());
}

#[test]
fn configured_limit_counts_existing_keys() {
    let (mut p, slot, generation) = open(vec![key("mac", "MacBook Pro", Value::Null), key("phone", "MacBook Pro", Value::Null)]);
    p.session.step(&[Event::Source { slot, generation, value: input(&1.into()) }]).unwrap();
    p.handle("primary", &[]);
    assert_eq!(p.performed(), [("ui.info".into(), vec!["Passkeys.MaxLimitReached".into()])]);
    assert!(!p.session.effects().iter().any(|e| matches!(e, Effect::Subscribe { .. })));
    assert_eq!(p.value("createEnabled"), true.into());
    p.session.step(&[Event::Source { slot, generation, value: input(&3.into()) }]).unwrap();
    p.handle("primary", &[]);
    assert_eq!(subscription(&p, "passkeys.create").2, [1.into()]);
}

#[test]
fn cancellation_and_failures_allow_retry() {
    let (mut p, _, _) = open(vec![]);
    creation(&mut p, 1, "cancelled", Value::Null);
    assert!(p.performed().is_empty());
    for attempt in [2, 3] {
        creation(&mut p, attempt, "failed", Value::Null);
        assert_eq!(p.performed(), [("ui.info".into(), vec!["UnknownError".into()])]);
    }
    assert_eq!(p.value("items"), Value::list(vec![]));
}

fn pending(p: &Page, expected: bool) {
    let row = p.find("mac").unwrap();
    assert_eq!(p.property(row, PropKey::Busy), Some(expected.into()));
    let nodes = p.session.instances();
    let spinner = p
        .kinds(NodeKind::InfiniteProgress)
        .into_iter()
        .any(|i| std::iter::successors(Some(i as u32), |&i| nodes[i as usize].parent).any(|i| i as usize == row));
    assert_eq!(spinner, expected);
}

#[test]
fn delete_menu_confirmation_and_retries() {
    let (mut p, _, _) = open(vec![key("mac", "MacBook Pro", Value::Null)]);
    let row = p.session.instances()[p.find("mac").unwrap()];
    assert!(
        !row.properties
            .slice(p.session.properties())
            .unwrap()
            .iter()
            .any(|v| v.key == PropKey::OnTap as u16 && v.action.is_some())
    );
    p.act("mac", PropKey::OnMenu, &[]);
    let entry = record([
        ("title", "Passkeys.Delete".into()),
        ("id", "mac".into()),
        ("destructive", true.into()),
        ("icon", "menu_delete".into()),
    ]);
    assert_eq!(p.performed(), [("ui.menu".into(), vec!["deletePicked".into(), list([entry])])]);
    p.handle("deletePicked", &["missing".into()]);
    assert!(p.performed().is_empty());
    p.handle("deletePicked", &["mac".into()]);
    assert_eq!(
        p.performed(),
        [(
            "ui.confirm".into(),
            vec![
                "deleteConfirmed".into(),
                "Passkeys.DeleteTitle".into(),
                "Passkeys.DeleteConfirmation".into(),
                "Passkeys.Delete".into(),
                true.into(),
                "Modal.Cancel".into()
            ]
        )]
    );
    assert!(p.calls().is_empty());
    let mut alerts = Vec::new();
    for result in [Ok(false.into()), Err("network".into()), Err("cancelled".into()), Ok(true.into())] {
        pending(&p, false);
        p.handle("deletePicked", &["mac".into()]);
        p.handle("deleteConfirmed", &[]);
        let call = p.call();
        assert_eq!(call.name, "passkeys.delete");
        assert_eq!(call.arguments, ["mac".into()]);
        assert_eq!(p.value("busy"), "mac".into());
        pending(&p, true);
        p.handle("deletePicked", &["mac".into()]);
        assert!(p.performed().is_empty() && p.calls().is_empty());
        p.handle("deleteConfirmed", &[]);
        assert!(p.performed().is_empty() && p.calls().is_empty());
        p.answer(&call, result);
        alerts.extend(p.performed());
        assert_eq!(p.value("busy"), "".into());
    }
    assert_eq!(alerts, vec![("ui.info".into(), vec!["UnknownError".into()]); 2]);
    assert_eq!(p.value("items"), Value::list(vec![]));
    assert_eq!(p.property(p.kinds(NodeKind::Media)[0], PropKey::Height), Some(100.into()));
}
