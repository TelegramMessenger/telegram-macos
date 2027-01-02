use super::*;
use language::record;
use loom_runtime::environment::{Environment, Translations};

fn upgrade(reduce: bool) -> Page {
    let s = screen("InputDataUI", "passcode.database-upgrade");
    let strings = Translations::new([
        ("Telegram.UpgradeDatabase.Title", "Optimizing Database"),
        ("Telegram.UpgradeDatabase.Text", "Telegram needs to optimize its database."),
        ("Opmize.DatabaseView.KeepOpen", "Keep Telegram open."),
    ])
    .unwrap();
    let env = Environment::default().with_translations(strings.into());
    let calls = bindings(&s, &["theme.scale", "motion.reduced"]);
    let mut p = Page::open(&s.document, Trust::App, &[], &calls, env);
    let (slot, generation, _) = subscription(&p, "motion.reduced");
    p.session.step(&[Event::Source { slot, generation, value: loom_runtime::session::Input::Bool(reduce) }]).unwrap();
    p
}

fn prop(p: &Page, id: &str, key: PropKey) -> Value {
    let value = p.property(p.find(id).unwrap(), key);
    if key == PropKey::Opacity && value.is_none() {
        return 1.into();
    }
    value.unwrap()
}

#[test]
fn overlay_starts_at_rest() {
    let p = upgrade(false);
    for id in ["content", "upgrade"] {
        assert_eq!(prop(&p, id, PropKey::Opacity).as_double(), Some(1.));
        assert_eq!(prop(&p, id, PropKey::Animation).as_double(), Some(0.));
    }
    assert_eq!(prop(&p, "content", PropKey::Scale).as_double(), Some(1.));
    assert_eq!(prop(&p, "content", PropKey::OffsetY).as_double(), Some(0.));
}

#[test]
fn dismiss_fades_and_lifts_unless_motion_reduced() {
    for reduce in [false, true] {
        let mut p = upgrade(reduce);
        p.handle("dismiss", &[]);
        assert_eq!(p.value("dismissing"), true.into());
        assert_eq!(prop(&p, "content", PropKey::Opacity).as_double(), Some(1.));
        assert_eq!(prop(&p, "upgrade", PropKey::Opacity).as_double(), Some(0.));
        assert_eq!(prop(&p, "content", PropKey::Scale).as_double(), Some(if reduce { 1. } else { 1.06 }));
        assert_eq!(prop(&p, "content", PropKey::OffsetY).as_double(), Some(if reduce { 0. } else { -10.6 }));
        let curve = record([("duration", 0.35.into()), ("curve", "easeIn".into()), ("delay", 0.2.into())]);
        for id in ["content", "upgrade"] {
            assert_eq!(prop(&p, id, PropKey::Animation), curve);
        }
    }
}

#[test]
fn host_removes_overlay_only_after_fade() {
    let mut p = upgrade(false);
    p.session.step_at(0., vec![Event::Handler("dismiss", &[])], true, false, false).unwrap();
    let timers: Vec<_> = p
        .session
        .effects()
        .iter()
        .filter_map(|e| match e {
            Effect::Timer { id, schedule: Some(schedule) } => Some((*id, *schedule)),
            _ => None,
        })
        .collect();
    assert_eq!(timers.len(), 1);
    assert_eq!(timers[0].1, (0, 0.55));
    assert!(p.emitted().is_empty());
    p.session.step(&[Event::Timer(timers[0].0)]).unwrap();
    assert_eq!(p.emitted(), [("dismissed".into(), vec![])]);
}

#[test]
fn progress_accessibility_tracks_advance_and_reset() {
    let mut p = upgrade(false);
    assert_eq!(prop(&p, "upgrade", PropKey::AccessibilityLabel), "Optimizing Database".into());
    assert_eq!(prop(&p, "upgrade", PropKey::AccessibilityRole), "progressIndicator".into());
    let message = "Telegram needs to optimize its database., Keep Telegram open.";
    assert_eq!(prop(&p, "upgrade", PropKey::AccessibilityValue), message.into());
    for (part, label) in [(0.42, "42%"), (0., message)] {
        p.handle("advance", &[part.into()]);
        assert_eq!(prop(&p, "upgrade", PropKey::AccessibilityValue), label.into());
    }
}
