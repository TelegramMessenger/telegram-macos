use telegram_particles::emoji_pattern::Set;
use telegram_qr_placement::*;

fn near(found: Pair, expected: Pair, accuracy: f64) {
    let is_near = (0..2).all(|i| (found[i] - expected[i]).abs() <= accuracy);
    assert!(is_near, "{found:?} {expected:?}");
}

#[test]
fn a_glide_ends_where_its_speed_carries_it() {
    let mut pan = Pan::default();
    pan.begin(0.0);
    pan.update([10.0, 0.0]);
    pan.end([10.0, 0.0], [1000.0, 0.0], 1.0);
    near(pan.offset(1.0), [10.0, 0.0], 0.001);
    near(pan.offset(20.0), [10.0 + 1000.0 * 0.35, 0.0], 0.01);
}

#[test]
fn a_caught_glide_goes_on_from_its_place() {
    let mut pan = Pan::default();
    pan.begin(0.0);
    pan.end([0.0, 50.0], [0.0, 800.0], 0.0);
    let before = pan.offset(0.2);
    pan.begin(0.2);
    near(pan.offset(0.2), before, 0.001);
    pan.update([0.0, 5.0]);
    near(pan.offset(0.3), [before[0], before[1] + 5.0], 0.001);
}

#[test]
fn the_stretch_goes_on_from_the_spring_that_was_caught() {
    let mut pan = Pan::default();
    pan.begin(0.0);
    pan.update([150.0, 0.0]);
    pan.end([150.0, 0.0], [0.0; 2], 0.0);
    let before = pan.stretch(0.1);
    assert!(before[0] > 30.0);
    pan.begin(0.1);
    near(pan.stretch(0.1), before, 0.001);
    pan.update([10.0, 0.0]);
    near(pan.stretch(0.1), [before[0] + 10.0, before[1]], 0.001);
}

#[test]
fn a_page_is_active_until_the_pattern_settles() {
    let mut page = Page::default();
    assert!(!page.is_active(0.0));
    page.drag([0.0; 2], false, 0.0);
    assert!(page.is_active(5.0));
    page.drag([0.0; 2], true, 5.0);
    assert!(page.is_active(6.5));
    assert!(!page.is_active(6.7));
}

#[test]
fn a_drag_throws_the_pattern_with_its_last_speed() {
    let (mut pan, mut drag) = (Pan::default(), Drag::default());
    drag.move_to([0.0; 2], false, 1.0, &mut pan);
    assert!(pan.is_dragging());
    drag.move_to([10.0, -20.0], false, 1.1, &mut pan);
    near(pan.offset(1.1), [10.0, -20.0], 0.001);
    drag.move_to([10.0, -20.0], true, 1.1, &mut pan);
    assert!(!pan.is_dragging());
    near(pan.offset(30.0), [10.0 + 100.0 * 0.35, -20.0 - 200.0 * 0.35], 0.01);
    drag.move_to([5.0, 0.0], false, 30.0, &mut pan);
    drag.move_to([5.0, 0.0], true, 30.0, &mut pan);
    near(pan.offset(60.0), [50.0, -90.0], 0.01);
}

#[test]
fn releasing_the_button_where_the_drag_stopped_keeps_its_speed() {
    for (pause, speed) in [(0.0, 100.0), (0.004, 100.0), (0.05, 100.0), (0.2, 0.0), (0.5, 0.0)] {
        let (mut pan, mut drag) = (Pan::default(), Drag::default());
        drag.move_to([0.0; 2], false, 1.0, &mut pan);
        drag.move_to([10.0, 0.0], false, 1.1, &mut pan);
        drag.move_to([10.0, 0.0], true, 1.1 + pause, &mut pan);
        near(pan.offset(30.0), [10.0 + speed * 0.35, 0.0], 0.01);
    }
}

#[test]
fn the_tilt_eases_towards_the_pointer_and_back() {
    let size = [400.0, 200.0];
    let tilted = || {
        let mut tilt = Tilt::default();
        tilt.point(Some([300.0, 0.0]), size);
        near(tilt.step(), [-0.35 * 0.08, 0.175 * 0.08], 1e-9);
        for _ in 0..200 {
            tilt.step();
        }
        near(tilt.value(), [-0.35, 0.175], 1e-4);
        tilt
    };
    for outside in [None, Some([400.0, 100.0]), Some([-1.0, 100.0]), Some([100.0, 200.0])] {
        let mut leaving = tilted();
        leaving.point(outside, size);
        for _ in 0..200 {
            leaving.step();
        }
        near(leaving.value(), [0.0; 2], 1e-4);
    }
}

#[test]
fn the_pattern_drifts_and_its_past_lies_between_the_samples() {
    let mut drift = Drift::default();
    let [from, to] = [0.0, 1.0].map(|time| drift.path(time));
    assert!((to[0] - from[0]).hypot(to[1] - from[1]) > 0.5);
    drift.record(Sample::default());
    drift.record(Sample { time: 0.4, path: [2.0, 4.0], flow: [10.0, 20.0] });
    let half = drift.sample(0.2);
    near(half.path, [1.0, 2.0], 0.001);
    near(half.flow, [5.0, 10.0], 0.001);
}

#[test]
fn the_mesh_follows_the_pointer_and_the_hand_but_covers_the_page() {
    let (size, mut page) = ([400.0, 740.0], Page::default());
    let still = page.mesh(size, 0.0).unwrap();
    near(still.size, [400.0 * 1.24, 740.0 * 1.24], 1e-9);
    page.tilt.point(Some([0.0; 2]), size);
    page.tilt.step();
    let tilted = page.mesh(size, 0.0).unwrap();
    let [across, along] = page.tilt.value();
    near(tilted.origin, [still.origin[0] + across * 12.0, still.origin[1] - along * 22.2], 1e-9);
    page.drag([0.0; 2], false, 0.0);
    for pull in [-9000.0, 9000.0] {
        page.drag([pull; 2], false, 0.1);
        let Rect { origin, size: covered } = page.mesh(size, 0.1).unwrap();
        for i in 0..2 {
            assert!(origin[i] < 0.0 && origin[i] + covered[i] > size[i], "{pull}");
            assert!((origin[i] - still.origin[i]) * pull > 0.0);
        }
    }
    assert_eq!(page.mesh([0.0, 740.0], 0.0), None);
    assert_eq!(page.mesh(size, f64::NAN), None);
}

#[test]
fn a_page_without_a_place_is_refused_and_moves_on() {
    let mut page = Page::default();
    let view = View { size: [400.0, 740.0], reveal_center: [200.0, 340.0], time: 1.0, born_at: 0.0 };
    let sets = [Set { at: 0.0, files: vec![7] }];
    for broken in [View { time: f64::NAN, ..view }, View { size: [0.0, 740.0], ..view }] {
        assert_eq!(page.gifts(&broken, None), None);
        assert_eq!(page.emoji(&broken, &sets), None);
    }
    assert_eq!(page.gifts(&view, None), Page::default().gifts(&view, None));
    assert_eq!(page.emoji(&view, &[]), None);
    assert!(page.emoji(&view, &sets).is_some());
}

#[test]
fn the_card_sits_above_the_panel_with_and_without_a_username() {
    for (shows_username, height) in [(false, 300.0), (true, 319.0)] {
        let found = card([400.0, 740.0], shows_username);
        assert_eq!(found, Rect { origin: [50.0, 340.5 - height / 2.0], size: [300.0, height] });
    }
}

#[test]
fn an_exported_card_is_centred_and_fits() {
    let canvas = [360.0, 640.0];
    let Rect { origin, size } = Rect::fitted(canvas, [264.0, 318.0]);
    near([origin[0] + size[0] / 2.0, origin[1] + size[1] / 2.0], [180.0, 320.0], 0.001);
    assert!(size[0] <= 360.0 * 0.74 + 0.001 && size[1] <= 640.0 * 0.62 + 0.001);
    near([size[0] / size[1], 0.0], [264.0 / 318.0, 0.0], 1e-9);
}

#[test]
fn exported_points_follow_the_card() {
    let screen_card = Rect { origin: [69.0, 250.0], size: [264.0, 318.0] };
    let export = Export::new([360.0, 640.0], [402.0, 874.0], screen_card);
    let (card, scale) = (export.card, export.scale);
    assert_eq!(scale, card.size[0] / 264.0);
    let middle: Pair = std::array::from_fn(|i| card.origin[i] + card.size[i] / 2.0);
    let mapped = card.map([201.0 + 40.0, 250.0 - 30.0], &screen_card);
    near(mapped, [middle[0] + 40.0 * scale, middle[1] - (159.0 + 30.0) * scale], 0.001);
    near(export.center, [middle[0], middle[1] + (437.0 - 409.0) * scale], 0.001);
}

#[test]
fn an_export_fades_at_the_edge_and_draws_the_symbols_first() {
    let (size, card) = ([402.0, 874.0], card([402.0, 874.0], false));
    let export = Export::new(size, size, card);
    let gifts = export.gifts().unwrap();
    let first = gifts.iter().position(|sprite| sprite.picture == Picture::Model).unwrap();
    assert!(gifts[..first].iter().all(|sprite| sprite.picture == Picture::Symbol) && first > 100);
    assert!(gifts[first..].iter().all(|sprite| sprite.picture == Picture::Model));
    let emoji = export.emoji(3).unwrap();
    assert_eq!(export.emoji(3).unwrap(), emoji);
    for index in 0..3 {
        assert!(emoji.iter().any(|sprite| sprite.picture == Picture::Emoji(index)));
    }
    for sprite in &emoji {
        let edge = (0..2).flat_map(|i| [sprite.center[i], size[i] - sprite.center[i]]).fold(f64::MAX, f64::min);
        assert!(edge > 0.0 && sprite.opacity > 0.0);
        assert_eq!(sprite.opacity == 1.0, edge / 90.0 >= 0.25, "{edge}");
    }
    assert_eq!(export.emoji(0), Some(Vec::new()));
    assert!(Export::new(size, [f64::NAN; 2], card).emoji(3).is_none());
    assert!(Export::new(size, [f64::NAN; 2], card).gifts().is_none());
}
