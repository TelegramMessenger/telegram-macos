mod text;

#[test]
fn swift_answers() {
    let mut lines = include_str!("swift.txt").lines();
    let mut cases = 0;
    while let (Some(input), Some(expected)) = (lines.next(), lines.next()) {
        let (sizes, options) = text::case(input);
        assert_eq!(text::answer(&sizes, options), expected, "{input}");
        cases += 1;
    }
    assert_eq!(cases, 250);
}
