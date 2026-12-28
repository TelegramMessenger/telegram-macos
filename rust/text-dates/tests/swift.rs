mod common;

use common::{NOW, Utc};
use telegram_text_dates::*;

#[test]
fn recorded_swift_dates() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::parse(input).answer(), expected, "{input}");
        count += 1;
    }
    assert_eq!(count, 400);
}

#[test]
fn a_bad_capture_refuses_the_whole_message() {
    let good = Relative { range: 0..2, unit: Unit::Days, amount: Amount::One, dimension_label: false };
    let mut bad = Relative { range: 3..5, ..good.clone() };
    let run = |item: &Relative<'_>| extract(5, NOW, &Utc, &[], &[], &[good.clone(), item.clone()]);
    for range in [4..4, 3..6, 0..usize::MAX] {
        bad.range = range;
        assert_eq!(run(&bad), Err(Refusal::InvalidRange));
    }
    bad.range = 3..5;
    for number in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.0] {
        bad.amount = Amount::Spelled(number);
        assert_eq!(run(&bad), Err(Refusal::InvalidAmount));
        let reference = Reference { seconds_since_2001: number, ..NOW };
        if !number.is_finite() {
            assert_eq!(extract(0, reference, &Utc, &[], &[], &[]), Err(Refusal::InvalidReference));
        }
    }
    bad.amount = Amount::Spelled(-0.0);
    assert_eq!(run(&bad).unwrap()[1].seconds_since_2001, NOW.seconds_since_2001);
    for text in ["", ".5", "1,", "1,2.3", "-1", "inf", "NaN"] {
        bad.amount = Amount::Digits(text);
        assert_eq!(run(&bad), Err(Refusal::InvalidAmount));
    }
}

#[test]
fn unclear_blocks_only_the_start_and_only_when_a_date_fails() {
    let mut candidate = Timed { range: 0..5, day: None, clock: None, unclear: [Some(3..8), None, None] };
    let items = [1..4, 4..6, 8..10].map(|range| Relative {
        range,
        amount: Amount::One,
        unit: Unit::Days,
        dimension_label: false,
    });
    let run = |item: &Timed| {
        extract(10, NOW, &Utc, std::slice::from_ref(item), &[], &items)
            .unwrap()
            .into_iter()
            .map(|d| d.range)
            .collect::<Vec<_>>()
    };
    assert_eq!(run(&candidate), [1..4, 8..10]);
    candidate.day = Some(Day::Relative(1));
    candidate.clock =
        Some(Clock { written: 14, minute: 0, colon_or_hour_unit: true, evening: false, periods: [None; 3] });
    candidate.range = 0..4;
    assert_eq!(run(&candidate), [0..4, 4..6, 8..10]);
}

#[test]
fn a_period_allows_one_hour_either_side_only_if_there_is_no_exact_fit() {
    let resolve = |hours| {
        let clock = Clock {
            written: 0,
            minute: 0,
            colon_or_hour_unit: true,
            evening: false,
            periods: [Some(Period { hours, am_or_pm: false }), None, None],
        };
        let item = Timed { range: 0..10, day: Some(Day::Relative(0)), clock: Some(clock), unclear: Default::default() };
        extract(10, NOW, &Utc, &[], &[item], &[])
    };
    assert_eq!(resolve(1 << 23).unwrap()[0].seconds_since_2001, NOW.seconds_since_2001 - 43200.0);
    assert_eq!(resolve(1 << 23 | 1 << 12).unwrap()[0].seconds_since_2001, NOW.seconds_since_2001);
    assert!(resolve(1 << 23 | 1 << 11).unwrap().is_empty());
    assert_eq!(resolve(1 << 24), Err(Refusal::InvalidPeriod));
}

fn timed(range: std::ops::Range<usize>) -> Timed {
    Timed {
        range,
        day: Some(Day::Relative(1)),
        clock: Some(Clock { written: 14, minute: 0, colon_or_hour_unit: true, evening: false, periods: [None; 3] }),
        unclear: Default::default(),
    }
}

#[test]
fn ordered_matches_skip_only_resolved_overlaps_but_check_every_range() {
    let mut days = [timed(0..3), timed(0..12), timed(2..7), timed(3..8)];
    days[1].day = Some(Day::Weekday(8));
    days[3].day = None;
    let times = [timed(3..6), timed(5..10), timed(6..8)];
    let run = |days: &[Timed]| extract(12, NOW, &Utc, days, &times, &[]);
    let ranges = run(&days).unwrap().into_iter().map(|d| d.range).collect::<Vec<_>>();
    assert_eq!(ranges, [0..3, 3..6, 6..8]);
    days[1].unclear[0] = Some(8..13);
    assert_eq!(run(&days), Err(Refusal::InvalidRange));
}

#[test]
fn earlier_matches_keep_priority_when_the_second_pass_starts_before_them() {
    let days = [timed(8..12), timed(16..20)];
    let times = [timed(0..2), timed(12..16), timed(7..18), timed(20..21), timed(2..9)];
    let relative = [21..24, 4..9, 3..5, 2..4, 9..11].map(|range| Relative {
        range,
        amount: Amount::One,
        unit: Unit::Hours,
        dimension_label: false,
    });
    let dates = extract(24, NOW, &Utc, &days, &times, &relative).unwrap();
    let ranges = dates.into_iter().map(|d| d.range).collect::<Vec<_>>();
    assert_eq!(ranges, [0..2, 2..4, 8..12, 12..16, 16..20, 20..21, 21..24]);
}

#[test]
fn relative_matches_alone_still_respect_input_priority() {
    let items = [6..9, 1..7, 0..6, 8..10, 9..11].map(|range| Relative {
        range,
        amount: Amount::One,
        unit: Unit::Hours,
        dimension_label: false,
    });
    let dates = extract(11, NOW, &Utc, &[], &[], &items).unwrap();
    let ranges = dates.into_iter().map(|d| d.range).collect::<Vec<_>>();
    assert_eq!(ranges, [0..6, 6..9, 9..11]);
}

#[test]
fn ordered_durations_only_skip_overlaps_with_a_resolved_match() {
    let rel = |range| Relative { range, unit: Unit::Days, amount: Amount::One, dimension_label: false };
    let ignored = Relative { dimension_label: true, ..rel(0..8) };
    let run = |values: &[Relative<'_>]| extract(9, NOW, &Utc, &[], &[], values).unwrap();
    let expected = run(&[rel(6..9), rel(1..6)]);
    assert_eq!(expected.len(), 2);
    assert_eq!(run(&[ignored, rel(1..6), rel(1..4), rel(5..8), rel(6..9)]), expected);
}
