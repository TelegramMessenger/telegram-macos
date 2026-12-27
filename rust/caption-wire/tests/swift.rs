#[path = "../examples/compare.rs"]
mod compare;

#[test]
fn answers_as_swift_recorded_them() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once('\t').expect("a case and its answer");
        assert_eq!(compare::answer(case), expected, "{case}");
        count += 1;
    }
    assert_eq!(count, 300);
}
