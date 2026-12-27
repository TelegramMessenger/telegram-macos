mod common;

use common::{answer, summary};

#[test]
fn every_answer_is_the_one_of_swift() {
    let answers = summary(|kind, input| answer(kind, input).into_bytes());
    assert_eq!(answers, include_str!("swift/answers.txt"));
}
