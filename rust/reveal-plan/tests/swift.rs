#![forbid(unsafe_code)]
mod common;

use telegram_reveal_plan::*;
use telegram_text_reveal::{Content, Line};

#[test]
fn swift_plans() {
    let records = include_str!("swift.txt");
    for line in records.lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
    assert_eq!(records.lines().count(), 400);
}

#[test]
fn damaged_inputs_return_no_plan() {
    let size = (100., 100.);
    let samples = [Sample { time: 0.1, count: 0 }, Sample { time: 0., count: 1 }];
    assert_eq!(plan(&[], size, Streams::Main(&samples), &[]), Err(Refusal::InvalidSamples));
    for time in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.0] {
        assert_eq!(plan(&[], size, Streams::Main(&[Sample { time, count: 0 }]), &[]), Err(Refusal::InvalidSamples));
    }
    assert_eq!(plan(&[], size, Streams::Main(&[]), &[]), Err(Refusal::NoSamples));
    let item = Item { start: 0, end: 10, frame: Rect { x: 0., y: 0., width: 10., height: 10. }, kind: Kind::Other };
    let past = [Segment { end: usize::MAX, no_animate: true, samples: &samples[..1] }];
    assert_eq!(plan(&[item], size, Streams::Draft(&past), &[]), Err(Refusal::InvalidSegments));
}

#[test]
fn completed_items_keep_their_order_across_a_partial_paragraph() {
    let line =
        [Line { left: 0., bottom: 20., visual_right: 10., content: Content::Unmeasured { length: 10, width: 10. } }];
    let items: Vec<_> = (0..4)
        .map(|i| Item {
            start: i * 10,
            end: i * 10 + 10,
            frame: Rect { x: 0., y: (i * 20) as f64, width: 10., height: 20. },
            kind: Kind::Text(&line),
        })
        .collect();
    let samples = [
        Sample { time: 0., count: 22 },
        Sample { time: 0.25, count: 22 },
        Sample { time: 0.5, count: 33 },
        Sample { time: 1., count: 40 },
    ];
    let pieces = [Piece::Text(3), Piece::Text(2), Piece::Unmapped, Piece::Element(1), Piece::Group(0)];
    let Decision::Show(result) = plan(&items, (10., 80.), Streams::Main(&samples), &pieces).unwrap() else { panic!() };
    assert_eq!(result.bounds, Bounds { width: 10., height: 60., items_max_y: 60. });
    assert_eq!(result.kept, [1, 2, 3, 4]);
    assert_eq!(result.delay, Some(0.5));
    assert_eq!(
        result.animations,
        [Animation {
            piece: 1,
            frames: vec![Sample { time: 0., count: 2 }, Sample { time: 0.5, count: i32::MAX as usize }]
        }]
    );
}

#[test]
fn invalid_geometry_and_ambiguous_time() {
    let size = (20., 10.);
    let samples = [Sample { time: -0., count: 0 }, Sample { time: 0., count: 1 }];
    assert_eq!(plan(&[], size, Streams::Main(&samples), &[]), Err(Refusal::InvalidSamples));
    let frame = Rect { x: 0., y: 0., width: 10., height: 10. };
    let lines = [Line { left: 0., bottom: 1., visual_right: f64::NAN, content: Content::Characters(&[]) }];
    let item = Item { start: 0, end: 10, frame, kind: Kind::Text(&lines) };
    assert_eq!(plan(&[item], size, Streams::Main(&samples[..1]), &[]), Err(Refusal::InvalidLayout));
    let items = [0, 9].map(|start| Item { start, end: start + 10, frame, kind: Kind::Other });
    assert_eq!(plan(&items, size, Streams::Main(&samples[..1]), &[]), Err(Refusal::InvalidLayout));
}

#[test]
fn a_fixed_group_waits_for_the_previous_stream() {
    let frame = Rect { x: 0., y: 0., width: 10., height: 10. };
    let items = [0, 10].map(|start| Item { start, end: start + 10, frame, kind: Kind::Other });
    let samples = [Sample { time: 0., count: 0 }, Sample { time: 0.5, count: 10 }, Sample { time: 1., count: 10 }];
    let tracks =
        [Segment { end: 1, no_animate: false, samples: &samples }, Segment { end: 2, no_animate: true, samples: &[] }];
    let Decision::Show(result) = plan(&items, (10., 10.), Streams::Draft(&tracks), &[Piece::Group(1)]).unwrap() else {
        panic!()
    };
    assert_eq!(result.bounds, Bounds { width: 0., height: 0., items_max_y: 0. });
    assert!(result.kept.is_empty());
    assert_eq!(result.delay, Some(0.5));
}

#[test]
fn a_timeline_exceeding_the_old_visit_budget_still_refreshes() {
    let frame = Rect { x: 0., y: 0., width: 1., height: 1. };
    let items: Vec<_> = (0..4097).map(|start| Item { start, end: start + 1, frame, kind: Kind::Other }).collect();
    let samples: Vec<_> = (0..4096).map(|n| Sample { time: n as f64, count: n }).collect();
    let Decision::Show(p) = plan(&items, (1., 1.), Streams::Main(&samples), &[]).unwrap() else { panic!() };
    assert_eq!(p.delay, Some(1.));
}

#[test]
fn refresh_without_frames_keeps_the_size_change_time() {
    let item = Item { start: 0, end: 10, frame: Rect { x: 0., y: 0., width: 10., height: 10. }, kind: Kind::Code };
    let samples = [Sample { time: 0., count: 2 }, Sample { time: 1., count: 10 }];
    assert_eq!(
        plan(&[item], (10., 10.), Streams::Main(&samples), &[Piece::Group(0)]),
        Ok(Decision::Refresh { delay: Some(1.), bounds: Bounds { width: 10., height: 10., items_max_y: 10. } })
    );
}

#[test]
fn the_growing_paragraph_reuses_lines_until_the_first_full_frame() {
    use telegram_text_reveal::Character;

    let glyphs = [2., 0., 3., 5.].map(|width| Character { width, offset: 0. });
    let lines = [10., 20., 30.].map(|bottom| Line {
        left: 0.,
        bottom,
        visual_right: 10.,
        content: Content::Characters(&glyphs),
    });
    let frame = Rect { x: 0., y: 0., width: 10., height: 10. };
    let items = [
        Item { start: 0, end: 10, frame, kind: Kind::Other },
        Item { start: 10, end: 40, frame: Rect { y: 10., height: 30., ..frame }, kind: Kind::Text(&lines) },
    ];
    let prefix = [Sample { time: 0.25, count: 10 }];
    let samples = [
        Sample { time: 0., count: 2 },
        Sample { time: 0.5, count: 20 },
        Sample { time: 0.5, count: 10 },
        Sample { time: 1., count: 12 },
        Sample { time: 1.5, count: 30 },
        Sample { time: 2., count: 5 },
    ];
    let segments = [
        Segment { end: 1, no_animate: false, samples: &prefix },
        Segment { end: 2, no_animate: false, samples: &samples },
    ];
    let pieces = [Piece::Element(0), Piece::Text(1)];
    let Decision::Show(p) = plan(&items, (10., 40.), Streams::Draft(&segments), &pieces).unwrap() else { panic!() };
    assert_eq!(p.delay, Some(1.));
    assert_eq!(p.kept, [0, 1]);
    assert_eq!(
        p.animations,
        [Animation {
            piece: 1,
            frames: vec![
                Sample { time: 0., count: 2 },
                Sample { time: 0.5, count: 4 },
                Sample { time: 1., count: 6 },
                Sample { time: 1.5, count: i32::MAX as usize },
                Sample { time: 2., count: 3 },
            ]
        }]
    );
}

#[test]
fn every_paragraph_of_a_stream_shows_what_a_single_measurement_shows() {
    use telegram_text_reveal::{Character, reveal};

    let mut seed = 0x2545_f491_4f6c_dd1du64;
    let mut random = move |limit: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % limit as u64) as usize
    };
    for case in 0..3000 {
        let widths = [0., 1., 2.5, 7.25, 0.1, 3.3, -1., 12.];
        let glyphs: Vec<Vec<Character>> = (0..24)
            .map(|_| (0..random(6)).map(|at| Character { width: widths[random(8)], offset: at as f64 }).collect())
            .collect();
        let lines: Vec<Vec<Line>> = (0..1 + random(6))
            .map(|_| {
                (0..random(5))
                    .map(|at| Line {
                        left: 0.,
                        bottom: 10. * (at + 1) as f64,
                        visual_right: random(30) as f64,
                        content: if random(8) == 0 {
                            Content::Unmeasured { length: random(5) as u32, width: widths[random(6)] }
                        } else {
                            Content::Characters(&glyphs[random(24)])
                        },
                    })
                    .collect()
            })
            .collect();
        let mut end = 0;
        let items: Vec<Item> = lines
            .iter()
            .map(|text| {
                let start = end;
                end += random(40);
                let frame = Rect { x: 0., y: 0., width: 100., height: 50. };
                Item { start, end, frame, kind: Kind::Text(text) }
            })
            .collect();
        let (mut time, mut count) = (0., random(10));
        let samples: Vec<Sample> = (0..1 + random(20))
            .map(|_| {
                time += random(3) as f64;
                count = if random(10) == 0 { random(end + 2) } else { count + random(12) };
                Sample { time, count }
            })
            .collect();
        let pieces: Vec<Piece> = (0..items.len()).map(Piece::Text).collect();
        let mut kept = Vec::new();
        let mut animations = Vec::new();
        for (piece, (item, text)) in items.iter().zip(&lines).enumerate() {
            let mut frames: Vec<Sample> = Vec::new();
            for (at, sample) in samples.iter().enumerate() {
                if samples.get(at + 1).is_some_and(|next| next.time == sample.time) {
                    continue;
                }
                let count = if sample.count >= item.end {
                    i32::MAX as usize
                } else if sample.count <= item.start {
                    0
                } else {
                    reveal(text, &[(sample.count - item.start) as i64])[0].count
                };
                if frames.last().is_none_or(|last| last.count != count) {
                    frames.push(Sample { time: sample.time, count });
                }
            }
            let first = samples.iter().rfind(|sample| sample.time == samples[0].time).unwrap().count;
            if first < item.end && first <= item.start {
                continue;
            }
            kept.push(piece);
            let all_full = samples
                .iter()
                .enumerate()
                .filter(|&(at, sample)| samples.get(at + 1).is_none_or(|next| next.time != sample.time))
                .all(|(_, sample)| sample.count >= item.end);
            if !all_full {
                animations.push(Animation { piece, frames });
            }
        }
        let decision = plan(&items, (100., 60.), Streams::Main(&samples), &pieces).unwrap();
        let Decision::Show(shown) = decision else { panic!("{case}") };
        assert_eq!(shown.kept, kept, "{case}");
        assert_eq!(shown.animations, animations, "{case}");
    }
}

#[test]
fn nested_table_refresh_keeps_the_first_bottom_separate_from_padding() {
    let rows = [Row { start: 2, bottom: 8. }, Row { start: 7, bottom: 19. }];
    let frame = Rect { x: 4., y: 5., width: 26., height: 48. };
    let child = [Item {
        start: 2,
        end: 12,
        frame: Rect { x: 1., y: 3., width: 25., height: 30. },
        kind: Kind::Table { title_height: 2., rows: &rows },
    }];
    let items = [Item { start: 0, end: 12, frame, kind: Kind::Details { title_height: 6., body: &child } }];
    let samples = [Sample { time: 0., count: 1 }, Sample { time: 0., count: 3 }, Sample { time: 0.4, count: 7 }];
    assert_eq!(
        plan(&items, (29., 60.), Streams::Main(&samples), &[Piece::Group(0)]),
        Ok(Decision::Refresh { delay: Some(0.4), bounds: Bounds { width: 29., height: 31., items_max_y: 24. } })
    );
}

#[test]
fn finished_draft_releases_the_fixed_footer_in_the_first_frame() {
    let items = [0, 10].map(|start| Item {
        start,
        end: start + 10,
        frame: Rect { x: 0., y: start as f64, width: 12., height: 10. },
        kind: Kind::Other,
    });
    let samples = [Sample { time: 0., count: 10 }];
    let groups =
        [Segment { end: 1, no_animate: false, samples: &samples }, Segment { end: 2, no_animate: true, samples: &[] }];
    let Decision::Show(p) = plan(&items, (20., 25.), Streams::Draft(&groups), &[Piece::Group(1)]).unwrap() else {
        panic!()
    };
    assert_eq!(p.bounds, Bounds { width: 12., height: 25., items_max_y: 20. });
    assert_eq!(p.kept, [0]);
    assert_eq!(p.delay, None);
}
