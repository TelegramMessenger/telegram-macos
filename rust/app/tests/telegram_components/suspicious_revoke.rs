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
