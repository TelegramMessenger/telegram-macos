use telegram_chunk_playback::{Part, Selection, for_seek, order, playable_buffer, playback_parts, should_buffer};

fn part(start: f64, end: f64) -> Part {
    Part { start, clipped_start: None, end }
}

fn places(selection: &Selection) -> Vec<usize> {
    selection.parts.iter().map(|part| part.index).collect()
}

#[test]
fn parts_are_ordered_by_start_and_equal_starts_keep_their_places() {
    assert_eq!(order(&[part(2.0, 4.0), part(0.0, 2.0), part(2.0, 5.0)]), Some(vec![1, 0, 2]));
    assert_eq!(order(&[part(0.0, 2.0), part(2.0, 4.0), part(2.0, 5.0)]), Some(vec![0, 1, 2]));
}

#[test]
fn buffering_ends_with_enough_ahead_and_after_the_deadline() {
    for (ahead, started, deadline, now, expected) in [
        (2.0, false, Some(5.5), 3.3, true),
        (1.0, false, Some(5.5), 5.49, true),
        (1.0, false, Some(5.5), 5.5, false),
        (1.0, true, Some(5.5), 3.3, false),
        (1.0, false, None, 3.3, false),
        (0.99, true, Some(5.5), 3.3, true),
        (0.99, false, Some(5.5), 6.0, true),
        (0.9, false, None, 0.0, true),
        (1.1, true, None, 0.0, false),
        (0.75, true, None, 0.0, true),
        (1.0, true, None, 0.0, false),
    ] {
        assert_eq!(should_buffer(ahead, 1.0, started, deadline, || now), expected, "{ahead} {started} {now}");
    }
}

#[test]
fn the_buffer_joins_small_gaps_and_counts_overlaps_once() {
    let first = part(0.0, 2.0);
    let upcoming = part(2.375, 3.125);
    let gapped = [part(0.0, 1.0), part(2.0, 4.0), part(4.5, 6.0), part(6.51, 8.0)];
    let cases: [(&[Part], f64, f64, Option<f64>); 13] = [
        (&[first, part(2.0, 2.5)], 1.6, 0.9, Some(2.5)),
        (&[first, part(2.0, 3.5)], 2.4, 1.1, Some(3.5)),
        (&[upcoming], 2.0, 0.75, Some(3.125)),
        (&[part(1.0, 2.0), upcoming], 2.0, 0.75, Some(3.125)),
        (&[part(1.0, 1.875), upcoming], 2.0, 0.75, Some(3.125)),
        (&[upcoming, part(3.125, 3.375)], 2.0, 1.0, Some(3.375)),
        (&[first, part(1.0, 3.0)], 0.5, 2.5, Some(3.0)),
        (&[part(0.0, 4.0), part(1.0, 2.0), part(4.0, 6.0)], 0.5, 5.5, Some(6.0)),
        (&gapped, 2.5, 3.0, Some(6.0)),
        (&gapped, 8.0, 0.0, Some(8.0)),
        (&gapped, 1.25, 0.0, Some(1.0)),
        (&gapped, 9.0, 0.0, None),
        (&[], 0.0, 0.0, None),
    ];
    for (parts, at, duration, end) in cases {
        let buffer = playable_buffer(parts, at);
        assert!((buffer.duration - duration).abs() < 0.000_001, "{at}: {buffer:?}");
        assert_eq!(buffer.end, end, "{at}");
    }
}

#[test]
fn a_kept_selection_is_the_one_a_fresh_look_would_make() {
    let parts = [part(0.0, 2.0), part(1.0, 1.5), part(1.75, 4.0), part(4.0, 6.0), part(6.75, 8.0), part(12.0, 14.0)];
    let mut previous: Option<Selection> = None;
    let mut compare = |timestamp: f64, is_playing| {
        let selection = playback_parts(&parts, timestamp, is_playing, previous.as_ref());
        let fresh = playback_parts(&parts, timestamp, is_playing, None);
        assert_eq!(selection.parts, fresh.parts, "{timestamp} {is_playing}");
        previous = Some(selection);
    };
    for timestamp in [1.0, 1.25] {
        compare(timestamp, true);
    }
    for is_playing in [true, false, true] {
        for edge in [0.0_f64, 1.5, 2.5, 3.5, 4.5, 6.25, 6.5, 8.5, 11.5, 14.5, 2.5, 1.5] {
            for timestamp in [edge.next_down(), edge, edge.next_up()] {
                compare(timestamp, is_playing);
            }
        }
    }
    for is_playing in [true, false, true] {
        compare(1.0, is_playing);
    }
}

#[test]
fn a_seek_past_the_last_part_waits_for_the_next_one() {
    let (first, next) = (part(0.0, 2.0), part(2.0, 4.0));
    for is_playing in [false, true] {
        let kept = playback_parts(&[first], 1.8, is_playing, None);
        for target in [2.0, 2.18] {
            let old = playback_parts(&[first], target, is_playing, Some(&kept));
            assert_eq!(places(&old), [0]);
            let waiting = for_seek(old.clone(), target, 30.0);
            assert!(waiting.parts.is_empty());
            assert_eq!(places(&playback_parts(&[first], 1.95, is_playing, Some(&waiting))), [0]);
            let both = playback_parts(&[first, next], target, is_playing, None);
            assert_eq!(places(&for_seek(both, target, 30.0)).last(), Some(&1));
            assert_eq!(places(&for_seek(old.clone(), target, 2.2)), [0]);
            assert_eq!(places(&for_seek(old, target, 0.0)), [0]);
        }
        assert_eq!(places(&for_seek(kept, 2.0_f64.next_down(), 30.0)), [0]);
    }
}

#[test]
fn an_overlapped_part_starts_where_the_one_before_it_ends() {
    let third = Part { clipped_start: Some(5.0), ..part(4.0, 6.0) };
    let parts = [part(0.0, 2.0), part(1.0, 1.5), part(1.75, 4.0), third, part(7.0, 9.0)];
    let cases: [(f64, bool, &[usize]); 6] = [
        (1.0, false, &[0]),
        (1.0, true, &[0, 2]),
        (1.5, false, &[0, 2]),
        (2.5, false, &[2]),
        (5.0, true, &[3]),
        (10.0, true, &[]),
    ];
    for (timestamp, is_playing, expected) in cases {
        assert_eq!(places(&playback_parts(&parts, timestamp, is_playing, None)), expected, "{timestamp}");
    }
    let ahead = playback_parts(&parts, 1.5, true, None);
    assert_eq!(places(&ahead), [0, 2, 3]);
    let clipped: Vec<Option<f64>> = ahead.parts.iter().map(|part| part.clipped_start).collect();
    assert_eq!(clipped, [None, Some(2.0), None]);
}
