#![forbid(unsafe_code)]

mod cases;

use telegram_text_runs::runs;

#[test]
fn same_runs_as_swift() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 544);
    for line in answers.lines() {
        let mut words = line.split_whitespace();
        let kind = words.next().unwrap();
        let n = words.next().unwrap().parse().unwrap();
        let result = runs(&cases::message(kind, n));
        assert_eq!(format!("{kind} {n} {} {:x}", result.len(), cases::hash(&result)), line);
    }
}

#[test]
fn a_mark_that_starts_later_can_have_lower_priority() {
    use telegram_text_runs::{Mark, Style};

    let ink =
        |lower, upper, key| Mark { lower, upper, reset: false, style: Style { ink: Some(key), ..Style::default() } };
    let marks = [ink(0, 20, 1), ink(4, 14, 2), ink(5, 8, 3), ink(2, 10, 4)];
    let actual: Vec<_> = runs(&marks).iter().map(|r| (r.location, r.length, r.ink)).collect();
    assert_eq!(actual, [(0, 2, Some(1)), (2, 8, Some(4)), (10, 4, Some(2)), (14, 6, Some(1))]);
}

#[test]
fn a_reset_can_outlast_one_field_and_uncover_another() {
    use telegram_text_runs::{Mark, Style};

    let marks = [
        Mark { lower: 0, upper: 10, style: Style { strike: true, ..Style::default() }, ..Mark::default() },
        Mark { lower: 0, upper: 6, style: Style { ink: Some(0), ..Style::default() }, ..Mark::default() },
        Mark { lower: 2, upper: 6, reset: true, ..Mark::default() },
        Mark { lower: 3, upper: 4, style: Style { ink: Some(1), ..Style::default() }, ..Mark::default() },
    ];
    let actual: Vec<_> = runs(&marks).iter().map(|r| (r.location, r.length, r.ink, r.strike)).collect();
    assert_eq!(actual, [(0, 2, Some(0), true), (3, 1, Some(1), false), (6, 4, None, true)]);
}

#[test]
fn ordered_marks_merge_only_touching_equal_styles() {
    use telegram_text_runs::{Mark, Style};

    let link = Style { ink: Some(1), ..Style::default() };
    let marks = [
        Mark { lower: 0, upper: 3, style: link, reset: false },
        Mark { lower: 3, upper: 5, style: link, reset: true },
        Mark { lower: 6, upper: 7, style: link, reset: false },
        Mark { lower: 7, upper: 9, reset: true, ..Mark::default() },
        Mark { lower: 9, upper: 11, style: link, reset: false },
    ];
    let ordered = runs(&marks);
    let spans: Vec<_> = ordered.iter().map(|r| (r.location, r.length, r.ink)).collect();
    assert_eq!(spans, [(0, 5, Some(1)), (6, 1, Some(1)), (9, 2, Some(1))]);
    let mut reversed = marks;
    reversed.reverse();
    assert_eq!(ordered, runs(&reversed));
}
