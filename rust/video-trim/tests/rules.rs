use telegram_video_trim::{Drag, Effect, Rect, Timeline, frame_path, mapped_run};

fn timeline(start: f64, end: f64, position: f64, duration: f64, width: f64) -> Timeline {
    let mut timeline = Timeline::default();
    timeline.width = width;
    timeline.update(duration, start, end, position);
    timeline
}

fn whole() -> Timeline {
    timeline(0., 10., 0., 10., 400.)
}

fn cut() -> Timeline {
    timeline(2., 8., 2., 10., 400.)
}

fn story() -> Timeline {
    let mut timeline = timeline(0., 4., 0., 10., 400.);
    timeline.story = true;
    timeline.maximum = Some(4.);
    timeline
}

fn close(value: f64, expected: f64, tolerance: f64) {
    assert!(
        (value - expected).abs() <= tolerance,
        "{value} != {expected}"
    );
}

fn seek_time(effects: Vec<Effect>) -> f64 {
    effects
        .into_iter()
        .find_map(|effect| match effect {
            Effect::Seek(time) => Some(time),
            _ => None,
        })
        .unwrap()
}

fn trimmed(effects: &[Effect]) -> Option<(f64, f64, bool)> {
    effects.iter().find_map(|effect| match *effect {
        Effect::Trim { start, end, right } => Some((start, end, right)),
        _ => None,
    })
}

#[test]
fn a_thumbnail_request_fits_the_strip_and_uses_the_display_scale() {
    let landscape = whole().thumbnails(1920., 1080., 2.).unwrap();
    assert_eq!((landscape.width, landscape.height), (72., 40.));
    assert_eq!((landscape.pixel_width, landscape.pixel_height), (144., 80.));
    assert_eq!(landscape.count, 6);
    assert_eq!(whole().thumbnails(1., 4., 1.).unwrap().width, 20.);
    let wide = timeline(0., 10., 0., 10., 2048.)
        .thumbnails(1., 4., 1.)
        .unwrap();
    assert_eq!((wide.width, wide.count), (32., 64));
}

#[test]
fn invalid_or_oversized_thumbnail_frames_are_rejected() {
    let narrow = timeline(0., 10., 0., 10., 1.);
    assert!(narrow.thumbnails(1., 1., 1.).is_none());
    assert!(whole().thumbnails(0., 0., 1.).is_none());
    assert!(whole().thumbnails(1., 1., f64::NAN).is_none());
    assert!(whole().thumbnails(52., 1., 2.).is_none());
}

#[test]
fn times_map_to_points_and_back() {
    let timeline = whole();
    for (time, x) in [(0., 12.), (5., 200.), (10., 388.), (50., 388.)] {
        close(timeline.x(time), x, 0.0001);
    }
    close(timeline.value(200.), 5., 0.0001);
    assert_eq!(timeline.value(-50.), 0.);
    close(timeline.value(1000.), 10., 0.0001);
}

#[test]
fn an_empty_duration_maps_to_the_start() {
    assert_eq!(timeline(0., 0., 0., 0., 400.).x(3.), 12.);
}

#[test]
fn a_press_on_the_strip_seeks_and_a_drag_follows_the_pointer() {
    let mut timeline = whole();
    let press = timeline.press(200.);
    assert_eq!(press.first(), Some(&Effect::BeginSeek));
    close(seek_time(press), 5., 0.0001);
    close(seek_time(timeline.move_by(20.)), 5.5319, 0.001);
    close(timeline.position, 5.5319, 0.001);
    assert_eq!(timeline.release(220.), [Effect::EndSeek]);
    assert_eq!(timeline.drag(), None);
}

#[test]
fn a_seek_stays_inside_the_trimmed_range() {
    let mut timeline = cut();
    timeline.press(200.);
    close(seek_time(timeline.move_by(500.)), 8., 0.0001);
    close(seek_time(timeline.move_by(-500.)), 2., 0.0001);
}

#[test]
fn a_press_outside_everything_does_nothing() {
    let mut timeline = cut();
    assert!(timeline.press(30.).is_empty());
    assert_eq!(timeline.drag(), None);
}

#[test]
fn the_left_handle_trims_the_start() {
    let mut timeline = cut();
    assert_eq!(timeline.press(80.), [Effect::BeginTrim]);
    assert_eq!(timeline.drag(), Some(Drag::Left(2.)));
    let (start, end, right) = trimmed(&timeline.move_by(37.6)).unwrap();
    close(start, 3., 0.0001);
    assert_eq!((end, right), (8., false));
}

#[test]
fn the_left_handle_keeps_the_minimum_duration() {
    let mut timeline = cut();
    timeline.press(80.);
    close(trimmed(&timeline.move_by(1000.)).unwrap().0, 7., 0.0001);
    close(trimmed(&timeline.move_by(-1000.)).unwrap().0, 0., 0.0001);
}

#[test]
fn the_maximum_duration_limits_the_left_handle() {
    let mut timeline = cut();
    timeline.maximum = Some(4.);
    timeline.press(80.);
    close(trimmed(&timeline.move_by(-1000.)).unwrap().0, 4., 0.0001);
}

#[test]
fn the_right_handle_trims_the_end() {
    let mut timeline = cut();
    assert_eq!(timeline.press(314.), [Effect::BeginTrim]);
    assert_eq!(timeline.drag(), Some(Drag::Right(8.)));
    let (_, end, right) = trimmed(&timeline.move_by(-37.6)).unwrap();
    close(end, 7., 0.0001);
    assert!(right);
    close(trimmed(&timeline.move_by(-1000.)).unwrap().1, 3., 0.0001);
}

#[test]
fn a_release_snaps_the_start_to_the_beginning() {
    let mut timeline = whole();
    assert_eq!(timeline.press(6.), [Effect::BeginTrim]);
    timeline.move_by(2.);
    assert!(timeline.start > 0.);
    let effects = timeline.release(8.);
    assert_eq!(trimmed(&effects).unwrap().0, 0.);
    assert_eq!(effects.last(), Some(&Effect::EndTrim));
    assert_eq!(timeline.start, 0.);
}

#[test]
fn a_release_far_from_the_beginning_does_not_snap() {
    let mut timeline = whole();
    timeline.press(6.);
    timeline.move_by(6.);
    assert_eq!(timeline.release(12.), [Effect::EndTrim]);
    assert!(timeline.start > 0.1);
}

#[test]
fn a_release_snaps_the_end_to_the_duration() {
    let mut timeline = whole();
    assert_eq!(timeline.press(392.), [Effect::BeginTrim]);
    timeline.move_by(-2.);
    assert!(timeline.end < 10.);
    let (_, end, right) = trimmed(&timeline.release(390.)).unwrap();
    assert_eq!((end, right), (10., true));
    assert_eq!(timeline.end, 10.);
}

#[test]
fn story_trimming_moves_the_whole_range_after_the_threshold() {
    let mut timeline = story();
    timeline.minimum = 0.5;
    assert!(timeline.press(100.).is_empty());
    assert_eq!(timeline.drag(), Some(Drag::PendingRange(0., 4.)));
    assert!(timeline.move_by(2.).is_empty());
    let effects = timeline.move_by(10.);
    assert_eq!(effects.first(), Some(&Effect::BeginTrim));
    let (start, end, _) = trimmed(&effects).unwrap();
    close(start, 0.2660, 0.001);
    close(end - start, 4., 0.0001);
    assert_eq!(timeline.release(110.), [Effect::EndTrim]);
}

#[test]
fn a_story_range_stays_inside_the_duration() {
    let mut timeline = story();
    timeline.press(100.);
    timeline.move_by(4.);
    let (start, end, _) = trimmed(&timeline.move_by(5000.)).unwrap();
    close(start, 6., 0.0001);
    close(end, 10., 0.0001);
}

#[test]
fn a_story_press_without_a_drag_seeks_on_release() {
    let mut timeline = story();
    timeline.press(100.);
    let effects = timeline.release(100.);
    assert_eq!(effects.first(), Some(&Effect::BeginSeek));
    assert_eq!(effects.last(), Some(&Effect::EndSeek));
    close(seek_time(effects), 2.3404, 0.001);
}

#[test]
fn the_story_right_handle_keeps_the_maximum_duration() {
    let mut timeline = story();
    timeline.minimum = 0.5;
    assert_eq!(timeline.press(170.), [Effect::BeginTrim]);
    let (start, end, _) = trimmed(&timeline.move_by(100.)).unwrap();
    close(end - start, 4., 0.0001);
    close(end, 6.6596, 0.001);
}

#[test]
fn the_story_playhead_wins_over_a_handle() {
    let mut timeline = story();
    timeline.maximum = None;
    assert_eq!(timeline.press(11.).first(), Some(&Effect::BeginSeek));
    assert_eq!(timeline.drag(), Some(Drag::Seek(11.)));
}

#[test]
fn a_disabled_timeline_ignores_input() {
    let mut timeline = whole();
    timeline.set_enabled(false);
    assert!(timeline.press(200.).is_empty());
    timeline.set_enabled(true);
    timeline.press(200.);
    assert!(timeline.drag().is_some());
    timeline.set_enabled(false);
    assert_eq!(timeline.drag(), None);
}

#[test]
fn handles_are_inert_while_trimming_is_disabled() {
    let mut timeline = whole();
    timeline.trimming = false;
    assert!(timeline.press(6.).is_empty());
    assert!(!timeline.layout().shows_frame);
}

#[test]
fn an_update_keeps_the_trim_while_dragging() {
    let mut timeline = cut();
    timeline.press(80.);
    timeline.update(10., 0., 5., 1.);
    assert_eq!(
        (timeline.start, timeline.end, timeline.position),
        (2., 8., 1.)
    );
}

#[test]
fn a_collapsed_movable_track_selects_or_moves() {
    let mut timeline = whole();
    timeline.collapsed = true;
    timeline.movable = true;
    assert!(timeline.press(100.).is_empty());
    assert_eq!(timeline.drag(), Some(Drag::PendingTrack));
    assert!(timeline.move_by(2.).is_empty());
    assert_eq!(
        timeline.move_by(5.),
        [Effect::BeginTrim, Effect::MoveTrack(5.)]
    );
    assert_eq!(timeline.move_by(9.), [Effect::MoveTrack(4.)]);
    assert_eq!(timeline.release(109.), [Effect::EndTrim]);
    assert!(timeline.press(100.).is_empty());
    assert_eq!(timeline.release(100.), [Effect::SelectTrack]);
}

#[test]
fn a_collapsed_fixed_track_selects_on_press() {
    let mut timeline = whole();
    timeline.collapsed = true;
    assert_eq!(timeline.press(100.), [Effect::SelectTrack]);
    assert_eq!(timeline.activate(), [Effect::SelectTrack]);
    assert!(whole().activate().is_empty());
}

#[test]
fn the_keyboard_steps_by_a_quarter_second() {
    let mut timeline = timeline(0., 10., 5., 10., 400.);
    let forward = timeline.step(true);
    assert_eq!(forward.first(), Some(&Effect::BeginSeek));
    assert_eq!(forward.last(), Some(&Effect::EndSeek));
    close(seek_time(forward), 5.25, 0.0001);
    close(seek_time(timeline.step(false)), 5., 0.0001);
}

#[test]
fn a_keyboard_step_stays_inside_the_trim() {
    close(seek_time(cut().step(false)), 2., 0.0001);
    let mut end = timeline(2., 8., 8., 10., 400.);
    close(seek_time(end.step(true)), 8., 0.0001);
}

#[test]
fn the_keyboard_is_ignored_without_a_duration_or_when_collapsed() {
    assert!(timeline(0., 0., 0., 0., 400.).step(true).is_empty());
    let mut collapsed = whole();
    collapsed.collapsed = true;
    assert!(collapsed.step(true).is_empty());
}

#[test]
fn the_layout_of_a_trimmed_range() {
    let layout = cut().layout();
    assert!(layout.shows_frame);
    close(layout.frame.x, 75.2, 0.0001);
    close(layout.frame.width, 249.6, 0.0001);
    assert_eq!((layout.frame.y, layout.frame.height), (4., 40.));
    close(layout.curtain_left_width, 86.2, 0.0001);
    close(layout.curtain_right_x, 313.8, 0.0001);
    close(layout.curtain_right_width, 86.2, 0.0001);
    assert_eq!((layout.left_grip_x, layout.grip_y), (4.5, 14.));
    close(layout.right_grip_x, 243.1, 0.0001);
    assert_eq!(layout.left_handle.width, 24.);
    close(layout.left_handle.x, 69.2, 0.0001);
    close(layout.right_handle.x, 306.8, 0.0001);
    assert_eq!(layout.color, "#f8d74a");
}

#[test]
fn the_color_follows_the_trimming_state() {
    let mut timeline = whole();
    assert_eq!(timeline.layout().color, "#ffffff");
    timeline.press(6.);
    assert_eq!(timeline.layout().color, "#f8d74a");
    let mut story = story();
    story.maximum = None;
    assert_eq!(story.layout().color, "#ffffff");
    story.press(168.);
    assert_eq!(story.layout().color, "#ffd300");
}

#[test]
fn the_frame_path_is_a_rounded_ring_with_a_hole() {
    let path = frame_path(400., 40.);
    assert!(path.starts_with("M9 0 H391 C395.971 0 400 4.029 400 9"));
    assert_eq!(path.matches('Z').count(), 2);
    assert!(path.contains("M13 1.5"));
}

#[test]
fn the_frame_path_drops_a_hole_that_would_be_too_small() {
    assert_eq!(frame_path(20., 40.).matches('Z').count(), 1);
    assert_eq!(frame_path(17., 40.), "");
    assert_eq!(frame_path(400., 17.), "");
}

#[test]
fn the_playhead_follows_the_position_inside_the_trim() {
    let (frame, hidden) = timeline(0., 10., 5., 10., 400.).playhead(5., None);
    assert_eq!(
        frame,
        Rect {
            x: 199.,
            y: 0.,
            width: 2.,
            height: 48.
        }
    );
    assert!(!hidden);
    let trimmed = timeline(2., 8., 9., 10., 400.);
    assert_eq!(trimmed.playhead(9., None).0.x, 311.);
    assert_eq!(trimmed.playhead(0., None).0.x, 86.);
}

#[test]
fn the_playhead_spans_an_adjoining_track() {
    let timeline = timeline(0., 10., 5., 10., 400.);
    for (x, width, height) in [(150., 100., 96.), (300., 50., 48.)] {
        let adjoining = Rect {
            x,
            y: 48.,
            width,
            height: 48.,
        };
        assert_eq!(timeline.playhead(5., Some(adjoining)).0.height, height);
    }
}

#[test]
fn the_playhead_hides_while_trimming_and_when_collapsed() {
    let mut trimming = timeline(0., 10., 5., 10., 400.);
    trimming.press(6.);
    assert!(trimming.playhead(5., None).1);
    let mut collapsed = timeline(0., 10., 5., 10., 400.);
    collapsed.collapsed = true;
    assert!(collapsed.playhead(5., None).1);
}

#[test]
fn a_mapped_run_holds_clamps_and_stops_with_the_track() {
    assert_eq!(mapped_run(1., 10., 3., 1., 5.), (1., 5., 2.));
    assert_eq!(mapped_run(4., 10., 3., 1., 5.), (2., 5., 0.));
    let (start, end, delay) = mapped_run(9., 10., 3., 1., 5.);
    assert_eq!((start, delay), (end, 0.));
    assert_eq!(mapped_run(4., 5., 3., 1., 5.), (2., 3., 0.));
}
