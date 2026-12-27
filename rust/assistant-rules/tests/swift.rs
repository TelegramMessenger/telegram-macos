mod common;

#[test]
fn recorded_swift_answers() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 300);
    for line in answers.lines() {
        let (seed, expected) = line.split_once(' ').unwrap();
        assert_eq!(common::answer(seed.parse().unwrap()), expected, "seed {seed}");
    }
}
