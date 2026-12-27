mod answers;

#[test]
fn answers_of_swift() {
    let recorded = include_str!("swift.txt");
    let mut count = 0;
    for line in recorded.lines() {
        let (input, expected) = line.split_once('\t').unwrap();
        assert_eq!(answers::answer(input), expected, "{}", &input[..input.len().min(80)]);
        count += 1;
    }
    assert!(count > 20);
}
