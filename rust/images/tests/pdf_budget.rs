mod budget_cases;

use budget_cases::Case;
use telegram_images::pdf_budget::{Refusal, WorkingSet};

#[test]
fn recorded_answers_of_swift() {
    let recorded = include_str!("pdf_budget.txt");
    assert!(recorded.lines().count() >= 200);
    for (number, line) in recorded.lines().enumerate() {
        let (case, expected) = line.split_once('\t').expect("case and answer");
        assert_eq!(Case::parse(case).answer(), expected, "line {}", number + 1);
    }
}

#[test]
fn reserves_up_to_the_limit_and_asks_for_the_shared_budget() {
    let mut set = WorkingSet::new(10, |more| more < 8);
    assert_eq!(set.reserve(-1), Err(Refusal::Limit));
    assert_eq!(set.reserve(11), Err(Refusal::Limit));
    assert_eq!(set.reserve(0), Ok(()));
    assert_eq!(set.reserve(8), Err(Refusal::Busy));
    assert_eq!(set.reserve(7), Ok(()));
    assert_eq!(set.reserve(4), Err(Refusal::Limit));
    assert_eq!(set.bytes(), 7);
}
