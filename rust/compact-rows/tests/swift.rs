mod common;

use telegram_compact_rows::*;

#[test]
fn recorded_swift_answers() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 400);
    for line in answers.lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
}

#[test]
fn rows_keep_valid_frames_but_cards_need_all_three() {
    let size = Size { width: 70.0, height: 24.0 };
    let frame = Rect { x: 8.0, y: 1.0, size };
    let bad = Rect { x: f64::NAN, ..frame };
    let plan = Plan {
        height: Some(53.0),
        bubble: Some(bad),
        content: Some(frame),
        stamp: Some(frame),
        badge: Some(bad),
        fact: Some(frame),
        reactions: Some(frame),
    };
    let row = plan.row(Some(f64::INFINITY), true);
    assert_eq!(row.block_width, 0.0);
    assert_eq!(row.bubble, Rect::default());
    assert_eq!(row.content, frame);
    assert_eq!(row.badge, None);
    assert_eq!(row.fact, Some(frame));
    assert_eq!(row.reactions, Some(frame));
    let card = plan.card(500.0, Some(360.0), Some(320.0), true, size);
    assert!(!card.drawable);
    assert_eq!(card.row, Row { height: 24.0, block_width: 320.0, ..Row::default() });
    assert!(card.moved(300.0, None, 2.0).is_none());
}

#[test]
fn call_fits_exactly_and_photo_changes_the_reply_inset() {
    let size = Size { width: 70.0, height: 20.0 };
    let call = CardKind::Call { text_x: 40.0, subtitle_width: 30.0 };
    let measure = |block| call.measure(size, 24.0, block, 90.0, 0.0, false);
    assert!(!measure(104.0).below);
    assert!(measure(104.0_f64.next_down()).below);
    let invoice = CardKind::Invoice { photo: true, bubble_inset: 10.0 }.measure(size, 0.0, 300.0, 90.0, 0.0, false);
    assert_eq!(invoice.elements_inset, 10.0);
    assert_eq!(invoice.reply_fill, 52.0);
    assert_eq!(invoice.stamp.height, 16.0);
}

#[test]
fn duplicate_begin_keeps_the_prefix_and_the_lag_is_capped() {
    let mut tracks = Tracks::default();
    assert_eq!(tracks.update(0, "missing", 0.0, str::eq), None);
    tracks.begin(0, 0.0);
    tracks.update(0, "HelloWorld", 100.0, str::eq);
    tracks.begin(0, 100.05);
    let text = format!("HelloWorld {}", "a".repeat(40));
    let window = tracks.update(0, &text, 100.0625, str::eq).unwrap();
    let r = window.reveal(100.0625).unwrap().unwrap();
    assert_eq!((r.from, r.to, r.duration), (5, 51, 0.25));
    assert!(window.blocks(&[], 100.0625).unwrap().is_empty());
    assert_eq!(window.reveal(100.3125), Ok(None));
    assert_eq!(tracks.update(0, "", 101.0, str::eq), None);
}

#[test]
fn only_finished_tracks_are_removed_in_update_order() {
    let mut tracks = Tracks::default();
    for key in 0..33 {
        tracks.begin(key, 0.0);
        tracks.update(key, "hi", 0.0, str::eq);
    }
    tracks.update(0, "still showing", 0.01, str::eq);
    tracks.begin(33, 1.0);
    assert!(tracks.update(0, "active", 1.0, str::eq).is_some());
    for key in 1..=2 {
        assert!(tracks.update(key, "evicted", 1.0, str::eq).is_none());
    }
    assert!(tracks.update(3, "kept", 1.0, str::eq).is_some());
}

#[test]
fn invalid_restart_and_range_are_refused_only_for_live_windows() {
    let mut tracks = Tracks::default();
    tracks.begin(0, 0.0);
    let w = tracks.update(0, "x", f64::INFINITY, str::eq).unwrap();
    assert_eq!(w.reveal(0.0), Err(Refusal::RestartOutOfRange));
    assert_eq!(w.reveal(f64::NAN), Ok(None));
    let w = tracks.update(0, "hi", 0.0, str::eq).unwrap();
    let bad = [Range { location: i64::MIN, length: 1 }];
    assert_eq!(w.blocks(&bad, 0.0), Err(Refusal::RangeOverflow));
    assert_eq!(w.blocks(&bad, 1.0), Ok(vec![None]));
}

#[test]
fn edits_keep_the_shared_high_surrogate_across_byte_boundaries() {
    for padding in 0..=128 {
        let prefix = format!("é中🦀{}", "x".repeat(padding));
        let mut tracks = Tracks::default();
        tracks.begin(0, 0.0);
        tracks.update(0, &format!("{prefix}😀"), 0.0, str::eq);
        let text = format!("{prefix}😄!");
        let edit = tracks.update(0, &text, 1.0, str::eq).unwrap().reveal(1.0).unwrap().unwrap();
        let length = prefix.encode_utf16().count() as i64;
        assert_eq!((edit.from, edit.to), (length + 1, length + 3));
        let append = tracks.update(0, &format!("{text}🌍"), 2.0, str::eq).unwrap().reveal(2.0).unwrap().unwrap();
        assert_eq!((append.from, append.to), (length + 3, length + 5));
    }
}

#[test]
fn a_truncated_stream_can_grow_without_a_previous_window() {
    let mut tracks = Tracks::default();
    tracks.begin(0, 0.0);
    let prefix = "ab😄".repeat(36);
    tracks.update(0, &format!("{prefix}!"), 0.0, str::eq);
    assert_eq!(tracks.update(0, &prefix, 1.0, str::eq), None);
    let text = format!("{prefix}é");
    let w = tracks.update(0, &text, 2.0, str::eq).unwrap();
    let r = w.reveal(2.0).unwrap().unwrap();
    assert_eq!((r.from, r.to), (0, 145));
    assert_eq!(tracks.update(0, &format!("{prefix}e\u{301}"), 2.1, |_, _| true), Some(w));
    let next = tracks.update(0, &format!("{text}!"), 3.0, str::eq).unwrap().reveal(3.0).unwrap().unwrap();
    assert_eq!((next.from, next.to), (145, 146));
}
