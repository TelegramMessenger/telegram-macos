mod line;

#[test]
fn every_recorded_answer_of_swift() {
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let recorded = include_str!("swift.txt");
    for case in recorded.lines() {
        let (request, expected) = case.split_once('\t').unwrap_or((case, ""));
        assert_eq!(line::answer(request, 0, &platform), expected, "{request}");
    }
    assert!(recorded.lines().count() > 100);
}
