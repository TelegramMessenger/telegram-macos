#![forbid(unsafe_code)]

use telegram_display_layout::{Frame, Layout, Monitor, Rect};

#[test]
fn the_only_nonempty_monitor_starts_at_zero_and_keeps_its_source() {
    let screen = Monitor {
        identifier: "eDP-1",
        bounds: Rect { left: -1800, top: 200, right: 0, bottom: 1400 },
        work_area: Some(Rect { left: -1800, top: 200, right: 0, bottom: 1340 }),
        scale: 1.5,
        refresh_rate: 60.0,
        is_primary: false,
    };
    let empty = Monitor { bounds: Rect { right: -1800, ..screen.bounds }, is_primary: true, ..screen };
    let layout = Layout::new(&[empty, screen]).unwrap();
    let only = layout.screens()[0];
    assert_eq!(only.source, 1);
    assert_eq!(only.frame, Frame { x: 0.0, y: 0.0, width: 1200.0, height: 800.0 });
    assert_eq!(only.visible, Frame { x: 0.0, y: 40.0, width: 1200.0, height: 760.0 });
}
