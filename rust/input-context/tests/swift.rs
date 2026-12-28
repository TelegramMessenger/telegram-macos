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

#[test]
fn command_names_require_a_boundary_after_the_caret() {
    use telegram_input_context::{COMMAND, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let command = |text: &str, at| query_at(text, at..at, false, &platform).filter(|r| r.kinds == COMMAND);
    assert_eq!(command("/abc_2 next", 6).unwrap().range, 1..6);
    assert_eq!(command("/", 1).unwrap().range, 1..1);
    assert!(command("/abc_2", 5).is_none());
    assert!(command("/a\u{301}", 2).is_none());
}
