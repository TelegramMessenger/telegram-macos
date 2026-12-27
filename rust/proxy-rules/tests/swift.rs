mod answers;

#[test]
fn every_recorded_case_is_answered_as_by_swift() {
    let recorded = include_str!("swift.txt");
    assert_eq!(recorded.lines().count(), 2_000);
    for line in recorded.lines() {
        let (case, expected) = line.split_once('|').unwrap();
        assert_eq!(answers::work(case)(), expected, "{case}");
    }
}
