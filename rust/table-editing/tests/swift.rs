#[allow(dead_code)]
#[path = "../examples/compare.rs"]
mod compare;

#[test]
fn recorded_answers_of_swift() {
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once('>').unwrap();
        assert_eq!(compare::answer(case), expected, "{case}");
    }
}
