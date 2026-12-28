#[path = "../examples/compare.rs"]
mod compare;

#[test]
fn offsets_before_between_and_after_edits() {
    use telegram_preview_ranges::PreviewEdits;
    let mut text = vec![97; 9];
    let edits = PreviewEdits::new(&[(6..7, "xyz"), (2..4, "")], &mut text).unwrap();
    let expected = [0, 1, 2, 2, 2, 3, 4, 7, 8, 9];
    for (i, &a) in expected.iter().enumerate() {
        for (j, &b) in expected.iter().enumerate() {
            assert_eq!(edits.remap(i as i64..j as i64), (a < b).then_some(a..b));
        }
    }
}

#[test]
fn answers_as_swift_recorded_them() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once('\t').expect("a case and its answer");
        assert_eq!(compare::answer(case), expected, "{case}");
        count += 1;
    }
    assert_eq!(count, 400);
}

#[test]
fn a_covering_edit_keeps_its_original_index() {
    use telegram_preview_ranges::PreviewEdits;
    let mut text: Vec<_> = "abcde".encode_utf16().collect();
    let edits = PreviewEdits::new(&[(9..12, "x"), (-5..4, "Y"), (0..2, "Z")], &mut text).unwrap();
    assert_eq!(edits.indices(), &[1]);
    assert_eq!(edits.ranges(), &[0..4]);
    assert_eq!(String::from_utf16(&text).unwrap(), "Ye");
}

#[test]
fn surviving_pieces_move_with_the_last_replacement_before_them() {
    use telegram_preview_ranges::{PreviewEdits, pieces};

    let mut text: Vec<_> = "abcdefghijklmn".encode_utf16().collect();
    let changes = [(11..13, ""), (6..8, ""), (4..6, "😀"), (1..2, "xy")];
    let edits = PreviewEdits::new(&changes, &mut text).unwrap();
    assert_eq!(String::from_utf16(&text).unwrap(), "axycd😀ijkn");
    assert_eq!(edits.remaining(i64::MIN..i64::MAX), [0..1, 3..5, 7..10, 10..11]);
    assert!(edits.remaining(4..8).is_empty());
    for start in 0..=14 {
        for end in start..=14 {
            let expected: Vec<_> =
                pieces(start..end, edits.ranges()).into_iter().map(|piece| edits.remap(piece).unwrap()).collect();
            assert_eq!(edits.remaining(start..end), expected, "{start}..{end}");
        }
    }
}

#[test]
fn removed_ends_and_empty_edits_leave_no_extra_pieces() {
    use telegram_preview_ranges::PreviewEdits;

    assert!(PreviewEdits::new(&[(0..0, "x")], &mut Vec::new()).is_none());
    let mut text = String::from("a😀bc");
    let edits = PreviewEdits::remove(&[0..1, 1..3, 3..3, 4..i64::MAX], &mut text).unwrap();
    assert_eq!(text, "b");
    assert_eq!(edits.remaining(0..5), vec![0..1]);
    assert!(edits.remaining(5..i64::MAX).is_empty());
    assert!(edits.remaining(i64::MIN..0).is_empty());
}

#[test]
fn removals_keep_original_units_and_protect_surrogate_pairs() {
    use telegram_preview_ranges::PreviewEdits;
    let mut text = String::from("a\r\nbcdef");
    assert!(PreviewEdits::remove(&[], &mut text).is_none());
    let edits = PreviewEdits::remove(&[1..4, 3..6], &mut text).unwrap();
    assert_eq!(text, "aef");
    assert_eq!(edits.original(1..6).as_deref(), Some("\r\nbcd"));
    let mut emoji = String::from("a😀b");
    assert!(PreviewEdits::remove(&[1..2], &mut emoji).is_none());
    assert_eq!(emoji, "a😀b");
}

#[test]
fn original_fragment_keeps_utf16_slice_boundaries() {
    use telegram_preview_ranges::PreviewEdits;
    let input: Vec<_> = "ab\0c👍я".encode_utf16().collect();
    let edits = PreviewEdits::new(&[(0..1, "z")], &mut input.clone()).unwrap();
    for a in 0..=input.len() + 1 {
        for b in 0..=input.len() + 1 {
            assert_eq!(edits.original(a as i64..b as i64), input.get(a..b).map(String::from_utf16_lossy));
        }
    }
}
