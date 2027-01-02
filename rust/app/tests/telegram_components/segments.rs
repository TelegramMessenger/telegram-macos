use super::desktop_input::{Screen, at};
use loom_runtime::{
    controls::{batch::Input, segments::Segments, segments_wheel::WheelEvent},
    layout::box_model::Size,
    model::{Frame, Value},
    page::Surface,
    session::Input as Given,
};

const THREE: &str = r#"state picked = 0
state changes = 0
state taps = 0
VStack { Segments(titles: ["Overview", "Members", "Messages"], selected: picked).frame(width: 300).onChange { picked = newValue; changes = changes + 1 }.onTap { taps = taps + 1 }.id("s") }"#;

fn tabs(source: &str) -> Screen {
    let viewport = Size {
        width: 640.,
        height: 300.,
    };
    Screen::open(
        source,
        Surface {
            viewport,
            renders_frames: true,
            ..Surface::default()
        },
    )
}

fn strip(screen: &Screen) -> &Segments {
    let page = screen.page.snapshot().unwrap();
    let id = page.layout.identity(screen.element("s"));
    page.display.drawing().unwrap().strip_state(id).unwrap()
}

fn selection(screen: &Screen) -> (Option<usize>, Option<Frame>, bool) {
    let page = screen.page.snapshot().unwrap();
    let id = page.layout.identity(screen.element("s"));
    page.display.drawing().unwrap().strip_selection(id).unwrap()
}

fn slots(screen: &Screen) -> Vec<Frame> {
    let id = screen.page.snapshot().unwrap().layout.identity(screen.element("s"));
    screen.page.strip_slots(id).unwrap()
}

fn mid(slot: Frame) -> f64 {
    slot.x + slot.width / 2.
}

#[test]
fn drag_tracks_the_pill_and_releases_on_the_nearest_tab() {
    let mut screen = tabs(THREE);
    let frame = screen.place("s");
    let slots = slots(&screen);
    assert_eq!(slots.len(), 3);
    let point = |x, y| at(frame.x + x, frame.y + y);
    let drag = |x| Input::MovePress {
        point: point(x, 20.),
        threshold: 3.,
    };
    screen.input(&[Input::ClickPress {
        point: point(mid(slots[0]), 20.),
        clicks: 1,
    }]);
    assert!(strip(&screen).tracking());
    screen.input(&[drag(mid(slots[0]) + 60.)]);
    assert!((selection(&screen).1.unwrap().x - slots[0].x - 60.).abs() <= 0.5);
    screen.input(&[drag((mid(slots[1]) + mid(slots[2])) / 2.)]);
    let pill = selection(&screen).1.unwrap();
    assert_eq!([pill.x, pill.y, pill.width, pill.height], [150., 3., 98., 34.]);
    screen.input(&[drag(mid(slots[2]) + 10.)]);
    screen.input(&[Input::Release {
        point: point(mid(slots[2]) + 10., 60.),
        window_local: None,
        cancelled: false,
    }]);
    assert!(!strip(&screen).tracking());
    assert_eq!(screen.value("picked"), Value::Int(2));
    assert_eq!(screen.value("changes"), Value::Int(1));
    assert_eq!(screen.value("taps"), Value::Int(1));
    assert_eq!(selection(&screen).0, Some(2));
}

#[test]
fn release_outside_without_drag_keeps_the_selection() {
    let mut screen = tabs(THREE);
    let frame = screen.place("s");
    let x = frame.x + mid(slots(&screen)[1]);
    screen.input(&[Input::ClickPress {
        point: at(x, frame.y + 20.),
        clicks: 1,
    }]);
    screen.input(&[Input::Release {
        point: at(x + 1., frame.y + 80.),
        window_local: None,
        cancelled: false,
    }]);
    assert_eq!(screen.value("picked"), Value::Int(0));
    assert_eq!(screen.value("taps"), Value::Int(0));
    assert_eq!(selection(&screen).0, Some(0));
}

#[test]
fn tapping_the_selected_tab_only_fires_on_tap() {
    let mut screen = tabs(THREE);
    let frame = screen.place("s");
    let point = at(frame.x + mid(slots(&screen)[0]), frame.y + 20.);
    screen.input(&[Input::ClickPress { point, clicks: 1 }]);
    screen.input(&[Input::Release {
        point,
        window_local: None,
        cancelled: false,
    }]);
    assert_eq!(screen.value("changes"), Value::Int(0));
    assert_eq!(screen.value("taps"), Value::Int(1));
}

#[test]
fn overflow_wheel_and_drag_scroll_without_changing_selection() {
    let mut screen = tabs(
        r#"state picked = 0
VStack { Segments(titles: ["Photos", "Videos", "Files", "Music", "Voice", "Links", "GIFs"], selected: picked).frame(width: 260).onChange { picked = newValue }.id("s") }"#,
    );
    let frame = screen.place("s");
    let limit = strip(&screen).layout.maximum;
    assert!(limit > 0.);
    let center = at(mid(frame), frame.y + frame.height / 2.);
    for (dx, dy, shift, consumed, offset) in [
        (-40., 0., false, true, 40.),
        (0., -10., false, false, 40.),
        (0., -10., true, true, 50.),
    ] {
        let wheel = WheelEvent {
            delta: at(dx, dy),
            shift,
            ..Default::default()
        };
        assert_eq!(
            screen
                .page
                .route_segment_wheel(center, None, wheel, true)
                .unwrap()
                .consumed,
            consumed
        );
        assert_eq!(strip(&screen).scroll_offset, offset);
    }
    let point = at(frame.x + 70., frame.y + 20.);
    screen.input(&[Input::ClickPress {
        point: at(frame.x + 100., point.y),
        clicks: 1,
    }]);
    screen.input(&[Input::MovePress { point, threshold: 3. }]);
    assert_eq!(strip(&screen).scroll_offset, 80.);
    screen.input(&[Input::Release {
        point,
        window_local: None,
        cancelled: false,
    }]);
    assert_eq!(screen.value("picked"), Value::Int(0));
    screen.frame_at(1. / 60.);
    screen.set("picked", Given::Int(6));
    screen.frame();
    assert_eq!(strip(&screen).scroll_offset, limit);
}
