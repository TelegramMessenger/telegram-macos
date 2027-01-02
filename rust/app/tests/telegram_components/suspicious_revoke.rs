use super::*;

#[test]
fn warning_badge_insets_and_button_center() {
    let s = screen("SettingsUI", "passkeys.suspiciousrevoke");
    let calls = bindings(&s, &["time.tick", "ui.done", "ui.beep"]);
    let mut v =
        View::open(&s.document, &[("elapsed", 0.into())], Opening { size: [280., 500.], ..CHAT }, &calls, Default::default());
    for width in [280., 340.] {
        v.size = [width, 500.];
        v.layout();
        let [warning, badge, title, details, button] = ["warning", "handBadge", "title", "details", "acknowledge"].map(|id| {
            let i = v.page.snapshot().unwrap().layout.instance(v.named(id)).unwrap();
            v.page.inspected_frame(i).unwrap()
        });
        assert_eq!(warning.y, 20.);
        assert_eq!(
            [badge.x, badge.y, badge.width, badge.height],
            [(width - 80.) / 2., warning.y + warning.height + 20., 80., 80.]
        );
        let hand = v.named("hand");
        assert_eq!(v.tree().n(hand).parent, v.named("handBadge"));
        assert_eq!(v.frame(hand), [5., 5., 70., 70.]);
        assert_eq!(v.value_of("hand", PropKey::Image), Some("frames:app.hand_animation:once:tint".into()));
        assert!(v.value_of("hand", PropKey::Foreground).is_some_and(|v| v != Value::Null));
        assert_eq!(title.y, badge.y + badge.height + 20.);
        assert_eq!(details.y, title.y + title.height + 10.);
        assert_eq!([button.x, button.y, button.width, button.height], [20., details.y + details.height + 20., width - 40., 40.]);
        let e = v.named("acknowledge");
        let [_, y, _, h] = v.frame(v.children(e)[0]);
        let padding = v.tree().style(e).padding;
        assert!((y + h / 2. - (button.height - padding.top - padding.bottom) / 2.).abs() <= 0.5);
    }
}

#[test]
fn acknowledgement_requires_all_five_ticks_and_releases_the_subscription() {
    let s = screen("SettingsUI", "passkeys.suspiciousrevoke");
    assert_eq!(s.document.meta.get("presentation"), Some(&"modal".into()));
    assert_eq!(s.document.meta.get("analytics"), Some(&"app.login_prevented".into()));
    assert!(s.document.meta.get("closeButton").is_none());
    assert!(s.document.title.is_empty());
    let env = loom_runtime::environment::Environment::new(
        &[
            ("NewSessionReview.Modal.Button.Timeout", "Got It (%@)"),
            ("NewSessionReview.Modal.Button", "Got It"),
            ("NewSessionReview.Modal.Text", "We have terminated the login attempt from %1$@, %2$@."),
        ],
        &[],
    ).unwrap();
    let calls = bindings(&s, &["time.tick", "ui.done", "ui.beep"]);
    let initial = [("elapsed", 0.into()), ("location", "Berlin, Germany".into()), ("device", "Telegram Desktop".into())];
    let mut p = Page::open(&s.document, Trust::App, &initial, &calls, env);
    let (slot, generation, args) = subscription(&p, "time.tick");
    assert_eq!(args, [1000.into(), 5.into()]);
    assert_eq!(p.property(p.find("details").unwrap(), PropKey::Text),
        Some("We have terminated the login attempt from Berlin, Germany, Telegram Desktop.".into()));
    assert!(p.session.has_handler("close"));
    let tick = |elapsed| Event::Source { slot, generation, value: loom_runtime::session::Input::Int(elapsed) };
    for elapsed in 0..=5 {
        let enabled = elapsed == 5;
        if enabled {
            p.session.step(&[tick(5)]).unwrap();
            p.handle("close", &[]);
            assert_eq!(p.performed(), [("ui.beep".into(), vec![])]);
        }
        p.session.step(&[tick(elapsed)]).unwrap();
        assert!(p.performed().is_empty());
        let button = p.find("acknowledge").unwrap();
        let nodes = p.session.instances();
        let text = nodes.iter().position(|node| {
            let kind = |code| loom_runtime::layout::tree::Kind::from_code(code).unwrap();
            !kind(node.kind).transparent() && std::iter::successors(node.parent, |&i| nodes[i as usize].parent)
                .find(|&i| !kind(nodes[i as usize].kind).transparent()) == Some(button as u32)
        }).unwrap();
        let label = if enabled { "Got It".to_owned() } else { format!("Got It ({})", 5 - elapsed) };
        assert_eq!(p.property(text, PropKey::Text), Some(Value::string(&label)));
        assert_eq!(p.property(text, PropKey::Opacity).unwrap().as_double(), Some(if enabled { 1. } else { 0.5 }));
        assert_eq!(p.property(button, PropKey::Disabled), Some((!enabled).into()));
        let opacity = p.property(button, PropKey::Opacity).unwrap().as_double().unwrap();
        assert!((opacity - if enabled { 1. } else { 0.6 }).abs() < 0.001);
        p.tap("acknowledge");
        if enabled {
            assert_eq!(p.performed(), [("ui.done".into(), vec![])]);
        } else {
            assert!(p.performed().is_empty());
        }
        if elapsed == 4 {
            p.handle("close", &[]);
            assert_eq!(p.performed(), [("ui.beep".into(), vec![])]);
        }
    }
    assert_eq!(p.value("elapsed"), 5.into());
    assert_eq!(p.session.suspend_sources(), [(slot, generation)]);
}
