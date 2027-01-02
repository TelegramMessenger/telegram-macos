use super::*;
use language::{input, read};
use loom_runtime::{
    environment::{Environment, Translations},
    host::PureHost,
    session::Input,
    values::{Result, Values},
};

struct Deadline(bool);
impl PureHost for Deadline {
    fn reply(&self, name: &str, values: Values<'_>, args: &[loom_runtime::model::Value]) -> Result<Option<Input<'_>>> {
        assert_eq!(name, "app.fullDate");
        assert!(self.0);
        assert_eq!(args.len(), 1);
        assert_eq!(read(values, args[0]), 1_735_689_660_i64.into());
        Ok(Some(Input::Text("December 10 at 12:30")))
    }
}

fn frozen(deadline: i64, url: Value) -> Page {
    let s = screen("SettingsUI", "passkeys.frozenaccount");
    let meta = &s.document.meta;
    for (key, value) in
        [("presentation", "modal"), ("button", "FreezeAccount.OK"), ("returnKey", "primary"), ("analytics", "app.frozen_account")]
    {
        assert_eq!(meta.get(key), Some(&value.into()));
    }
    assert!(meta.get("closeButton").is_none());
    let texts = Translations::new([
        ("FreezeAccount.Option3.Text", "Appeal via [@SpamBot](appeal) before %@."),
        ("FreezeAccount.Option3.NoDeadline", "Appeal via [@SpamBot](appeal) to prevent deletion."),
    ])
    .unwrap();
    let env = Environment::default().with_translations(texts.into()).with_pure_host(if deadline > 0 {
        &Deadline(true)
    } else {
        &Deadline(false)
    });
    let calls = bindings(&s, &["account.config", "app.fullDate", "navigate.url", "ui.done"]);
    let mut p = Page::open(&s.document, Trust::App, &[], &calls, env);
    let mut keys = Vec::new();
    let mut updates = Vec::new();
    for effect in p.session.effects() {
        if let Effect::Subscribe { slot, generation, args, .. } = effect {
            let key = read(p.session.values(), args[0]).text();
            let value = match key.as_str() {
                "freeze_until_date" => {
                    if deadline == 0 {
                        Value::Null
                    } else {
                        deadline.into()
                    }
                }
                "freeze_appeal_url" => url.clone(),
                _ => panic!("unexpected key {key}"),
            };
            keys.push(key);
            updates.push(Event::Source { slot: *slot, generation: *generation, value: input(&value) });
        }
    }
    keys.sort();
    assert_eq!(keys, ["freeze_appeal_url", "freeze_until_date"]);
    p.session.step(&updates).unwrap();
    assert!(p.performed().is_empty());
    p
}

#[test]
fn primary_appeals_and_closes() {
    let mut p = frozen(1_735_689_660, Value::Null);
    for id in ["header", "options", "violation", "read-only", "appeal"] {
        assert!(p.find(id).is_some());
    }
    assert_eq!(
        p.property(p.find("appeal-text").unwrap(), PropKey::Text),
        Some("Appeal via [@SpamBot](appeal) before December 10 at 12:30.".into())
    );
    p.handle("primary", &[]);
    assert_eq!(p.performed(), [("navigate.url".into(), vec!["https://t.me/spambot".into()]), ("ui.done".into(), vec![])]);
    assert_eq!(p.value("deadline"), 1_735_689_660_i64.into());
}

#[test]
fn only_appeal_link_opens_configured_url_without_deadline() {
    let mut p = frozen(0, "https://t.me/appealbot".into());
    assert_eq!(
        p.property(p.find("appeal-text").unwrap(), PropKey::Text),
        Some("Appeal via [@SpamBot](appeal) to prevent deletion.".into())
    );
    p.act("appeal-text", PropKey::OnLink, &["other".into()]);
    assert!(p.performed().is_empty());
    p.act("appeal-text", PropKey::OnLink, &["appeal".into()]);
    assert_eq!(p.performed(), [("navigate.url".into(), vec!["https://t.me/appealbot".into()]), ("ui.done".into(), vec![])]);
}

#[test]
fn dismiss_closes_without_appeal() {
    let mut p = frozen(-1, Value::Null);
    p.tap("dismiss");
    assert_eq!(p.performed(), [("ui.done".into(), vec![])]);
}
