mod support;

#[test]
fn recorded_answers() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.rsplit_once(' ').unwrap();
        assert_eq!(support::answer(input), expected, "{input}");
        count += 1;
    }
    assert_eq!(count, 400);
}
