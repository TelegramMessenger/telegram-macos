mod line;

#[test]
fn inline_request_keeps_the_byte_range_after_a_standalone_space() {
    use telegram_input_context::{CONTEXT_REQUEST, query_at};
    let platform = line::Recorded::read(include_str!("classes.txt"));
    let request = |text: &str| query_at(text, 0..0, true, &platform).filter(|r| r.kinds == CONTEXT_REQUEST);
    let text = "@bot_2 слово";
    let r = request(text).unwrap();
    assert_eq!(r.range, 1..6);
    assert_eq!(r.query, Some(7..text.len()));
    assert!(request("@ query").is_none());
    assert!(request("@bot \u{301}query").is_none());
}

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
