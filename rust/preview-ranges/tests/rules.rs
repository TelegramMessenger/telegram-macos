use std::ops::Range;
use telegram_preview_ranges::{PreviewEdits, offsets, pieces};

fn cut(text: &mut String, cuts: &[Range<i64>]) -> Option<PreviewEdits> {
    PreviewEdits::remove(cuts, text)
}

fn replace(text: &mut String, back_to_front: &[(Range<i64>, &str)]) -> Option<PreviewEdits> {
    let mut units: Vec<u16> = text.encode_utf16().collect();
    let edits = PreviewEdits::new(back_to_front, &mut units);
    *text = String::from_utf16_lossy(&units);
    edits
}

fn units(text: &str) -> i64 {
    text.encode_utf16().count() as i64
}

#[test]
fn preview_deletion_intersections() {
    let mut text = String::from("0123456789");
    let edits = cut(&mut text, &[3..7]).unwrap();
    let marks = [0..3, 7..10, 4..6, 1..5, 5..9, 1..9, 8..8];
    let moved = marks.map(|mark| edits.remap(mark));
    assert_eq!(moved, [Some(0..3), Some(3..6), None, Some(1..3), Some(3..5), Some(1..5), None]);
    let mut text = String::from("01234");
    assert!(cut(&mut text, &[5..20]).is_none());
    assert_eq!(cut(&mut text, &[2..20]).unwrap().ranges(), &[2..5]);
}

#[test]
fn rtl_link_after_composed_emoji() {
    let mut text = String::from("A👩🏽‍💻שלום");
    let end = units(&text);
    let link = end - units("שלום");
    let edits = cut(&mut text, &[1..link]).unwrap();
    assert_eq!(text, "Aשלום");
    assert_eq!(edits.remap(link..end), Some(1..5));
    assert_eq!(edits.remap(link..end + 1), Some(1..5));
}

#[test]
fn preview_deletion_clips_marks_to_source_bounds() {
    let mut text = String::from("0123456789");
    let edits = cut(&mut text, &[3..7]).unwrap();
    assert_eq!(edits.remap(-2..2), Some(0..2));
    assert_eq!(edits.remap(8..12), Some(4..6));
    assert_eq!(edits.remap(-2..12), Some(0..6));
    assert_eq!(edits.remap(-2..0), None);
    assert_eq!(edits.remap(10..12), None);
}

#[test]
fn removing_excess_mark_preserves_base_and_link() {
    for mark in ["\u{304}", "\u{1D167}"] {
        let prefix = "A\u{300}\u{301}\u{302}\u{303}";
        let mut text = format!("{prefix}{mark}שלום");
        let link = units(prefix) + units(mark)..units(&text);
        let edits = cut(&mut text, &[units(prefix)..link.start]).unwrap();
        assert_eq!(text, format!("{prefix}שלום"));
        assert_eq!(edits.remap(link), Some(units(prefix)..units(&text)));
    }
}

#[test]
fn overflowing_lengths_are_clipped_before_editing() {
    let mut text = String::from("AB😀");
    let edits = cut(&mut text, &[offsets(2, i64::MAX)]).unwrap();
    assert_eq!(text, "AB");
    assert_eq!(edits.ranges(), &[2..4]);
    assert_eq!(edits.remap(offsets(1, i64::MAX)), Some(1..2));
    assert_eq!(edits.remap(offsets(-1, 2)), Some(0..1));
}

#[test]
fn invalid_lengths_and_missing_locations_leave_text_unchanged() {
    let mut text = String::from("AB");
    for (location, length) in [(1, i64::MIN), (1, 0), (i64::MAX, 1)] {
        assert!(cut(&mut text, &[offsets(location, length)]).is_none());
        assert_eq!(text, "AB");
    }
}

#[test]
fn preview_deletion_rejects_split_surrogates() {
    let mut text = String::from("A😀B");
    for range in [1..2, 2..3] {
        assert!(cut(&mut text, &[range]).is_none());
        assert_eq!(text, "A😀B");
    }
}

#[test]
fn split_surrogates_do_not_keep_other_ranges() {
    let mut text = String::from("A😀B😀");
    let edits = cut(&mut text, &[0..1, 1..2, 3..4, 5..9]).unwrap();
    assert_eq!(edits.ranges(), &[0..1, 3..4]);
    assert_eq!(text, "😀😀");
}

#[test]
fn replacements_share_one_pass() {
    let mut text = String::from("one two three");
    let edits = replace(&mut text, &[(8..13, "3"), (4..7, ""), (0..3, "first")]).unwrap();
    assert_eq!(text, "first  3");
    assert_eq!(edits.indices(), &[2, 1, 0]);
    let originals: Vec<_> = edits.ranges().iter().map(|range| edits.original(range.clone()).unwrap()).collect();
    assert_eq!(originals, ["one", "two", "three"]);
    let moved = [0..3, 0..13, 3..8, 5..9, 9..10, 4..7].map(|range| edits.remap(range));
    assert_eq!(moved, [Some(0..5), Some(0..8), Some(5..7), Some(6..8), None, None]);
    assert_eq!(edits.remaining(0..13), [5..6, 6..7]);
    assert_eq!(edits.remaining(2..9), [5..6, 6..7]);
    assert!(edits.remaining(8..13).is_empty());
}

#[test]
fn replacements_are_cut_to_the_free_text() {
    let mut text = String::from("abcdef");
    let changes = [(7..9, "x"), (3..9, "X"), (2..5, "YZ"), (2..3, "y"), (1..1, "w"), (-4..1, ""), (-4..-2, "z")];
    let edits = replace(&mut text, &changes).unwrap();
    assert_eq!(edits.indices(), &[5, 2, 1]);
    assert_eq!(edits.ranges(), &[0..1, 2..3, 3..6]);
    assert_eq!(text, "bYZX");
}

#[test]
fn pieces_lie_outside_the_cuts() {
    let cuts = [2..4, 4..5, 8..9];
    let found = [0..10, 2..5, 3..8, 5..8, 9..12].map(|range| pieces(range, &cuts));
    assert_eq!(found, [vec![0..2, 5..8, 9..10], vec![], vec![5..8], vec![5..8], vec![9..12]]);
}

#[test]
fn many_replacements_keep_their_places() {
    let count = 3000;
    let mut text = "ab ".repeat(count as usize);
    let changes: Vec<_> =
        (0..count).rev().map(|at| (at * 3..at * 3 + 2, if at % 2 == 0 { "c" } else { "" })).collect();
    let edits = replace(&mut text, &changes).unwrap();
    assert_eq!(edits.ranges().len(), count as usize);
    assert_eq!(text, "c  ".repeat(count as usize / 2));
    for index in [0, 1, count / 2, count - 1] {
        let even = index % 2 == 0;
        let start = index / 2 * 3 + if even { 0 } else { 2 };
        assert_eq!(edits.remap(index * 3..index * 3 + 2), even.then_some(start..start + 1));
        let after = if even { start + 1..start + 2 } else { start..start + 1 };
        assert_eq!(edits.remap(index * 3 + 2..index * 3 + 3), Some(after));
    }
}

#[test]
fn a_mark_stretches_splits_or_leaves_with_an_edit() {
    let mut text = String::from("abcdef");
    let edits = replace(&mut text, &[(2..4, "XYZ")]).unwrap();
    assert_eq!(edits.moved(0..6, true, false, false), [0..7]);
    assert_eq!(edits.moved(0..6, false, false, false), [0..2, 5..7]);
    assert_eq!(edits.moved(0..6, false, true, false), [0..7]);
    assert!(edits.moved(1..3, false, false, true).is_empty());
    assert_eq!(edits.moved(4..6, false, false, true), [5..7]);
}
