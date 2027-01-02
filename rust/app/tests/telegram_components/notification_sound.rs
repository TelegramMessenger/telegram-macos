use super::*;
use language::{input, record};

#[test]
fn only_the_reported_tone_is_checked_and_the_tree_keeps_its_size() {
    let screen = screen("SettingsUI", "settings.notificationsound");
    let calls = bindings(&screen, &["notifications.sounds"]);
    let mut p = Page::open(&screen.document, Trust::App, &[], &calls, Default::default());
    let (slot, generation, args) = subscription(&p, "notifications.sounds");
    assert_eq!(args, [record([("kind", "app".into())])]);
    let mut update = |tone, cloud, limit: i64, expected: &[&str]| {
        let sounds = record([("ready", true.into()), ("tone", tone), ("cloud", cloud), ("maxSavedCount", limit.into())]);
        p.session.step(&[Event::Source { slot, generation, value: input(&sounds) }]).unwrap();
        let nodes = p.session.instances();
        let mut checked = Vec::new();
        for i in 0..nodes.len() {
            if p.property(i, PropKey::Image) != Some("check".into()) || p.property(i, PropKey::Hidden) == Some(true.into()) {
                continue;
            }
            for ancestor in std::iter::successors(Some(i), |&n| nodes[n].parent.map(|x| x as usize)) {
                if let Some(id) = p.property(ancestor, PropKey::Id).map(|v| v.text()).filter(|id| !id.is_empty()) {
                    checked.push(id);
                }
            }
        }
        assert_eq!(checked, expected);
        nodes.len()
    };
    let count = update(Value::Null, Value::Null, 0, &[]);
    assert_eq!(update("modern.3".into(), Value::Null, 10, &["modern.3"]), count);
    update("default".into(), Value::list(vec![]), 10, &["default"]);
}
