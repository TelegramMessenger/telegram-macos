use super::*;
use loom_motion::CurveKind;
use loom_runtime::layout::request::{Aim, ScrollRequest};
use loom_runtime::layout::tree::Kind;
use loom_runtime::page::Scroll;

fn cards(count: usize) -> View {
    let rows = (0..count)
        .map(|i| match i % 3 {
            0 => format!(r#"Row(id: "r{i}") {{ RowTitle(text: "Row {i}"); Spacer() }}"#),
            1 => format!(r#"SwitchRow(title: "Row {i}", on: true, id: "r{i}")"#),
            _ => format!(r#"SelectorRow(title: "Row {i}", value: "v", id: "r{i}")"#),
        })
        .collect::<Vec<_>>()
        .join("\nRowSeparator()\n");
    let source = format!("Screen {{ SectionGap(); Card {{ {rows} }} }}");
    component_view("", &source, &[], [400., 300.], false)
}

#[test]
fn card_rows_keep_their_ids_and_ignore_missing_targets() {
    let mut view = cards(6);
    for i in 0..6 {
        assert!(view.page.named_instance(&format!("r{i}")).is_some());
    }
    assert!(!view.page.reveal_row("missing", 1., true, true));
}

#[test]
fn card_reveal_centers_the_row_with_its_separator() {
    let mut view = cards(40);
    assert!(view.page.reveal_row("r20", 1., false, false));
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    let row = view.page.named_instance("r20").unwrap();
    let layout = view.page.snapshot().unwrap().layout;
    let (frame, _) = layout.reveal_location(row, u32::MAX).unwrap();
    assert_eq!(frame.height, 41.);
    assert!((frame.y - (300. - 41.) / 2.).abs() <= 1.);
    assert!(view.offset(view.first(Kind::Scroll))[1] > 0.);
    assert_eq!(layout.reveal_flights().count(), 0);
}

#[test]
fn near_card_reveal_springs_from_the_current_offset() {
    let mut view = cards(40);
    assert!(view.page.reveal_row("r6", 1., true, false));
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    let (_, flight) = view.page.snapshot().unwrap().layout.reveal_flights().next().unwrap();
    let target = flight.to;
    assert!(target > 0.);
    assert_eq!(flight.place(flight.start()), 0.);
    assert_eq!(target - flight.residual(flight.start()), flight.place(flight.start()));
    assert_eq!(flight.residual(flight.start()), target);
    assert_eq!(flight.residual(flight.end()), 0.);
    let curve = flight.curve();
    let CurveKind::Spring { spring_duration, .. } = curve.kind else { panic!("expected spring") };
    assert!(spring_duration > 0.);
    assert!((spring_duration / curve.duration - 0.5 / 0.35).abs() <= 0.0001);
    view.surface.now = flight.end();
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    assert_eq!(view.page.snapshot().unwrap().layout.reveal_flights().count(), 0);
    assert_eq!(view.offset(view.first(Kind::Scroll))[1], target);
}

#[test]
fn scrolling_cancels_card_reveal_and_a_new_reveal_replaces_it() {
    let mut view = cards(40);
    let instance = view.page.snapshot().unwrap().layout.instance(view.first(Kind::Scroll)).unwrap();
    assert!(view.page.reveal_row("r30", 1., true, false));
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    assert_ne!(view.page.snapshot().unwrap().layout.reveal_flights().count(), 0);
    let scroll = Scroll { instance, distance: -40. };
    view.page.step(&[], &[scroll], view.surface, &mut view.letters).unwrap();
    assert_eq!(view.page.snapshot().unwrap().layout.reveal_flights().count(), 0);
    for id in ["r10", "r35"] {
        assert!(view.page.reveal_row(id, 1., true, false));
        view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    }
    let names: Vec<_> = view.page.snapshot().unwrap().layout.reveal_flights().map(|(name, _)| name).collect();
    assert_eq!(names, ["r35"]);
}

fn lazy_rows(count: i64, insets: [f64; 2], heights: &[(i64, f64)]) -> View {
    let items = language::list((0..count).map(|id| {
        let height = heights.iter().find(|pair| pair.0 == id).map(|pair| pair.1).unwrap_or(match id {
            1 | 250 => 52.,
            7 => 50.,
            8 => 48.,
            249 => 60.,
            _ => 40.,
        });
        language::record([("id", id.into()), ("height", height.into())])
    }));
    let source = r##"state items = []
ScrollView {
    List(spacing: 0) {
        for item in items key item.id {
            Rect().fill("#3366cc").frame(height: item.height).fillWidth().id("r\(item.id)")
        }
    }
}"##;
    let opening = Opening { size: [400., 300.], trust: Trust::User, insets: Some(insets), ..CHAT };
    let mut view = View::new(source, &[("items", items)], opening);
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    view
}

fn minimal(view: &mut View, id: &str, top: bool, previous: Option<&str>) {
    let request = ScrollRequest {
        id: id.into(),
        aim: Aim::Minimal { top, previous: 0. },
        animated: true,
        duration: None,
    };
    view.page.request_scroll_after(request, previous);
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
}

fn settled_offset(view: &mut View) -> f64 {
    view.surface.now += 1.;
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    assert_eq!(view.page.snapshot().unwrap().layout.reveal_flights().count(), 0);
    view.offset(view.first(Kind::Scroll))[1]
}

#[test]
fn visible_lazy_row_stays_still_at_either_edge() {
    let mut view = lazy_rows(400, [0., 0.], &[]);
    view.scroll_to(70.);
    let row = view.page.inspected_frame(view.page.named_instance("r5").unwrap()).unwrap();
    assert!(row.x >= 0. && row.y >= 0. && row.x + row.width <= 400. && row.y + row.height <= 300.);
    for top in [true, false] {
        minimal(&mut view, "r5", top, None);
        assert_eq!(view.offset(view.first(Kind::Scroll))[1], 70.);
        assert_eq!(view.page.snapshot().unwrap().layout.reveal_flights().count(), 0);
    }
}

#[test]
fn lazy_reveal_pages_to_either_edge_with_or_without_a_previous_row() {
    for (top, start, previous, gap, expected) in [
        (false, 400., None, 0., 90.),
        (true, 0., Some("r7"), 50., 292.),
        (false, 400., Some("r9"), 40., 130.),
        (true, 0., Some("r250"), 52., 290.),
    ] {
        let mut view = lazy_rows(400, [0., 0.], &[]);
        if start != 0. {
            view.scroll_to(start);
        }
        let row = view.page.inspected_frame(view.page.named_instance("r8").unwrap()).unwrap();
        assert!(if top { row.y > 300. } else { row.y + row.height < 0. });
        if let Some(id) = previous {
            if id == "r250" {
                assert_eq!(view.page.named_instance(id), None);
            } else {
                assert_eq!(view.frame(view.named(id))[3], gap);
            }
        }
        minimal(&mut view, "r8", top, previous);
        let (_, flight) = view.page.snapshot().unwrap().layout.reveal_flights().next().unwrap();
        if previous == Some("r7") {
            assert_eq!(flight.place(flight.start()), 0.);
            assert!(matches!(flight.curve().kind, CurveKind::Spring { spring_duration, .. } if spring_duration > 0.));
            assert!((flight.curve().duration - 0.35).abs() <= 0.0001);
        }
        assert_eq!(settled_offset(&mut view), expected, "{top} {previous:?}");
        let row = view.page.inspected_frame(view.page.named_instance("r8").unwrap()).unwrap();
        assert_eq!(if top { row.y } else { 300. - row.y - row.height }, gap);
    }
}

#[test]
fn lazy_reveal_rounds_the_row_before_applying_fractional_neighbors() {
    let heights = [(0, 40.375), (7, 50.25), (8, 48.625), (9, 40.125)];
    for (top, start, previous, expected) in [(true, 0., "r7", 293.), (false, 400., "r9", 132.)] {
        let mut view = lazy_rows(400, [0., 0.], &heights);
        view.scroll_to(start);
        let row = view.page.inspected_frame(view.page.named_instance("r8").unwrap()).unwrap();
        assert_eq!(row.y + start, 342.625);
        assert_eq!(row.height, 48.625);
        minimal(&mut view, "r8", top, Some(previous));
        assert_eq!(settled_offset(&mut view), expected);
    }
}

#[test]
fn lazy_reveal_respects_insets_even_for_short_or_partly_covered_rows() {
    let mut short = lazy_rows(6, [45., 45.], &[]);
    minimal(&mut short, "r5", false, None);
    assert_eq!(settled_offset(&mut short), 42.);

    let mut covered = lazy_rows(400, [25.25, 30.5], &[]);
    let row = covered.page.inspected_frame(covered.page.named_instance("r5").unwrap()).unwrap();
    assert!(row.x >= 0. && row.y >= 0. && row.x + row.width <= 400. && row.y + row.height <= 300.);
    assert!(row.y + row.height > 300. - 30.5);
    minimal(&mut covered, "r5", false, None);
    assert_eq!(settled_offset(&mut covered), 7.25);

    let mut inset = lazy_rows(400, [25.25, 30.5], &[]);
    minimal(&mut inset, "r8", true, None);
    assert_eq!(settled_offset(&mut inset), 342.);
    let row = inset.page.inspected_frame(inset.page.named_instance("r8").unwrap()).unwrap();
    assert_eq!(row.y, 25.25);
}

#[test]
fn lazy_reveal_clamps_both_ends_and_wrapping_cancels_motion() {
    let mut view = lazy_rows(400, [0., 0.], &[]);
    let end = view.furthest(view.first(Kind::Scroll));
    minimal(&mut view, "r399", true, None);
    assert_eq!(settled_offset(&mut view), end);
    assert_eq!(view.furthest(view.first(Kind::Scroll)), end);
    minimal(&mut view, "r0", false, None);
    assert_eq!(settled_offset(&mut view), 0.);

    for moving in [false, true] {
        let mut view = lazy_rows(400, [25.25, 0.], &[]);
        if moving {
            minimal(&mut view, "r399", false, None);
            assert_ne!(view.page.snapshot().unwrap().layout.reveal_flights().count(), 0);
        } else {
            view.scroll_to(view.furthest(view.first(Kind::Scroll)));
        }
        minimal(&mut view, "r0", true, Some("r399"));
        assert_eq!(view.offset(view.first(Kind::Scroll))[1], 0.);
        assert_eq!(view.page.snapshot().unwrap().layout.reveal_flights().count(), 0);
    }
}

#[test]
fn lazy_reveal_measures_the_far_neighbor_before_alignment() {
    let mut view = lazy_rows(400, [0., 0.], &[]);
    assert_eq!(view.page.named_instance("r249"), None);
    assert_eq!(view.page.named_instance("r250"), None);
    minimal(&mut view, "r250", true, None);
    assert_eq!(view.frame(view.named("r249"))[3], 60.);
    assert!(view.page.named_instance("r250").is_some());
    let (_, flight) = view.page.snapshot().unwrap().layout.reveal_flights().next().unwrap();
    assert_eq!(flight.place(flight.start()), 10050. - 300.);
    assert_eq!(settled_offset(&mut view), 10050.);
    assert_eq!(view.page.inspected_frame(view.page.named_instance("r250").unwrap()).unwrap().y, 0.);
}

#[test]
fn lazy_reveal_repeats_end_at_the_last_target_and_classic_reveal_centers() {
    let mut view = lazy_rows(400, [0., 0.], &[]);
    for id in ["r8", "r16", "r24"] {
        minimal(&mut view, id, true, None);
    }
    assert_eq!(settled_offset(&mut view), 990.);

    let mut view = lazy_rows(400, [0., 0.], &[]);
    assert!(view.page.named_instance("r8").is_some());
    assert!(view.page.reveal_row("r8", 1., true, false));
    view.page.step(&[], &[], view.surface, &mut view.letters).unwrap();
    assert_eq!(settled_offset(&mut view), 216.);
    let row = view.page.inspected_frame(view.page.named_instance("r8").unwrap()).unwrap();
    assert_eq!(row.y + row.height / 2., 150.);
}
