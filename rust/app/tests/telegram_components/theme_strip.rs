use super::*;
use loom_runtime::layout::tree::Kind;

#[test]
fn theme_strip_card_positions_selection_and_badges() {
    let source = r#"state themes = [["id": "a", "title": "Day", "image": "theme:a"], ["id": "b", "title": "Night", "image": "theme:b", "loading": true], ["id": "c", "title": "Tinted", "image": "theme:c", "platform": true, "isNew": true]]
state selected = "b"
Card(trailing: 0) { ThemeStrip(themes: themes, selected: selected) }"#;
    let doc = language::built(source, Some(&prelude()), &[]).unwrap().0.document;
    let v = View::open(&doc, &[], Opening { size: [400., 300.], ..CHAT }, &[], Default::default());
    let strip = v.first(Kind::HScroll);
    assert_eq!(v.frame(strip)[3], 74.);
    assert_eq!(v.tree().content(strip).width, 285.);
    let offsets: Vec<_> = v
        .children(strip)
        .into_iter()
        .filter(|&e| {
            let i = v.page.snapshot().unwrap().layout.instance(e).unwrap();
            v.property(i as usize, PropKey::Id).is_some_and(|s| s.text().starts_with("theme."))
        })
        .map(|e| v.frame(e)[0])
        .collect();
    assert_eq!(offsets, [5., 95., 185.]);
    let cards: Vec<_> = v
        .session()
        .instances()
        .iter()
        .enumerate()
        .filter_map(|(i, n)| {
            let props = n.properties.slice(v.session().properties()).unwrap();
            props.iter().any(|p| p.key == PropKey::OnTap as u16 && p.action.is_some()).then_some(i)
        })
        .collect();
    assert_eq!(cards.iter().map(|&i| v.property(i, PropKey::Id).unwrap().text()).collect::<Vec<_>>(), ["a", "b", "c"]);
    for (index, &i) in cards.iter().enumerate() {
        let mut e = v.element(i);
        let [mut x, mut y, w, h] = v.frame(e);
        while v.tree().n(e).parent != strip {
            e = v.tree().n(e).parent;
            let f = v.frame(e);
            x += f[0];
            y += f[1];
        }
        assert_eq!([x, y, w, h], [15. + index as f64 * 90., 0., 80., 55.]);
        assert_eq!(v.property(i, PropKey::BorderWidth).unwrap().as_double(), Some([1., 2., 1.][index]));
    }
    assert_eq!(v.property(cards[1], PropKey::AccessibilityRole), Some("radioButton".into()));
    assert_eq!(v.all(Kind::Spinner).len(), 1);
    assert_eq!(
        v.all(Kind::Image)
            .iter()
            .filter(|&&e| {
                let i = v.page.snapshot().unwrap().layout.instance(e).unwrap();
                v.property(i as usize, PropKey::Image) == Some("icon.newBadge".into())
            })
            .count(),
        1
    );
}

#[test]
fn theme_strip_hands_plain_wheel_to_the_page_at_both_ends() {
    use loom_runtime::controls::{Point, segments_wheel::WheelEvent};

    let source = r#"state themes = [["id": "a", "title": "Day", "image": "theme:a"], ["id": "b", "title": "Night", "image": "theme:b"], ["id": "c", "title": "Tinted", "image": "theme:c"]]
ThemeStrip(themes: themes, selected: "a")"#;
    let doc = language::built(source, Some(&prelude()), &[]).unwrap().0.document;
    let mut view = View::open(&doc, &[], Opening { size: [200., 300.], ..CHAT }, &[], Default::default());
    let strip = view.first(Kind::HScroll);
    assert!(!view.tree().is_pager(strip));
    let instance = view.page.snapshot().unwrap().layout.instance(strip).unwrap();
    let frame = view.page.inspected_frame(instance).unwrap();
    let point = Point { x: frame.x + frame.width / 2., y: frame.y + frame.height / 2. };
    let wheel = |view: &mut View, y| {
        let event = WheelEvent { delta: Point { x: 0., y }, ..Default::default() };
        view.page.route_strip_wheel(point, None, event, false, false).unwrap().target.map(|t| t.0)
    };
    assert_eq!(wheel(&mut view, -1.), Some(instance));
    assert_eq!(wheel(&mut view, 1.), None);
    let end = view.tree().content(strip).width - frame.width;
    assert!(end > 0.);
    view.scroll(strip, [end, 0.], false);
    assert_eq!(view.offset(strip)[0], end);
    assert_eq!(wheel(&mut view, -1.), None);
}
