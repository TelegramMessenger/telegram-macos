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
