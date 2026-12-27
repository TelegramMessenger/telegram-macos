use telegram_assistant_motion::{
    Click, Decision, Pace, Pacer, Point, Rect, Source, Viewport, decide, display_rate, moved_location, screen_frame,
    screen_point,
};

const PANEL: Rect = Rect::new(100.0, 100.0, 200.0, 150.0);

fn click(source: Source, x: f64) -> Click<'static> {
    let point = Point::new(x, 150.0);
    let panel = Some(PANEL);
    Click { source, point, panel, shields: &[], popups: &[], hits_panel: false, opening: false, modal: false }
}

#[test]
fn a_click_is_kept_near_the_panel_and_closes_it_elsewhere() {
    assert_eq!(decide(&click(Source::MainWindow, 98.0)), Decision::Keep { redispatch: true });
    assert_eq!(decide(&click(Source::MainWindow, 97.9)), Decision::Close { swallow: true });
    assert_eq!(decide(&click(Source::OtherApp, 301.9)), Decision::Keep { redispatch: true });
    assert_eq!(decide(&click(Source::OtherApp, 302.0)), Decision::Close { swallow: false });
    assert_eq!(decide(&click(Source::Overlay, 98.0)), Decision::Pass);
    assert_eq!(decide(&click(Source::Overlay, 0.0)), Decision::Close { swallow: true });
    assert_eq!(decide(&Click { panel: None, ..click(Source::MainWindow, 0.0) }), Decision::Pass);
    let flipped = [Rect::new(10.0, 200.0, -10.0, -100.0)];
    let popup = Click { popups: &flipped, ..click(Source::MainWindow, 0.0) };
    assert_eq!(decide(&popup), Decision::Keep { redispatch: false });
    assert_eq!(decide(&Click { point: Point::ZERO, ..popup }), Decision::DismissPopups);
    for busy in [Click { opening: true, ..popup }, Click { modal: true, ..popup }] {
        assert_eq!(decide(&Click { point: Point::ZERO, ..busy }), Decision::Pass);
    }
    assert_eq!(decide(&Click { hits_panel: true, ..click(Source::Overlay, 0.0) }), Decision::Pass);
}

#[test]
fn a_location_is_moved_only_past_one_point() {
    assert_eq!(screen_point(Point::new(3.0, 10.0), 100.0), Point::new(3.0, 90.0));
    let frame = Rect::new(10.0, 20.0, 5.0, 5.0);
    assert_eq!(moved_location(Point::new(1.0, 1.0), Point::new(12.0, 22.0), frame), None);
    assert_eq!(moved_location(Point::new(1.0, 1.0), Point::new(12.1, 22.0), frame).map(|p| p.y), Some(2.0));
}

#[test]
fn the_pace_settles_before_it_calms() {
    let mut pacer = Pacer::default();
    assert_eq!(pacer.update(true, true, 1.0), None);
    assert_eq!(pacer.update(true, true, 1.29), None);
    assert_eq!(pacer.update(true, true, 1.31), Some(Pace::Calm));
    assert_eq!(pacer.update(true, false, 1.32), Some(Pace::Paused));
    assert!(pacer.wake() && !pacer.wake() && pacer.pace() == Pace::Full);
    assert_eq!(pacer.update(false, false, 2.0), None);
    assert_eq!([None, Some(30), Some(90), Some(144)].map(display_rate), [60, 60, 90, 120]);
    assert_eq!(Pace::Calm.interval(120), Some(1.0 / 120.0 * 3.0));
    assert_eq!(Pace::Calm.interval(81), Some(1.0 / 81.0 * 3.0));
    assert_eq!(Pace::Paused.interval(60), None);
}

#[test]
fn the_viewport_surrounds_the_bubble_and_the_panel_inside_the_space() {
    let space = Rect::new(0.0, 0.0, 1000.0, 800.0);
    let still = Viewport { space, bubble_center: Point::new(50.5, 400.0), soap: false, panel: None, animating: false };
    assert_eq!(still.rect(), Rect::new(0.0, 322.0, 129.0, 156.0));
    assert_eq!(Viewport { soap: true, ..still }.rect(), Rect::new(0.0, 284.0, 167.0, 232.0));
    assert_eq!(Viewport { panel: Some(PANEL), ..still }.rect(), Rect::new(0.0, 60.0, 340.0, 418.0));
    assert_eq!(Viewport { animating: true, ..still }.rect(), space);
    let local = Rect::new(10.0, 20.0, 30.0, 40.0);
    assert_eq!(screen_frame(local, space, true), Rect::new(10.0, 740.0, 30.0, 40.0));
    assert_eq!(screen_frame(local, space, false), local);
}
