mod cases;

#[test]
fn recorded_swift_answers_match() {
    let answers = include_str!("answers.txt");
    let mut checked = 0usize;
    let mut buf = Vec::new();
    for line in answers.lines() {
        let (case_id, _) = line.split_once(' ').expect("case line");
        let (kind, id) = case_id.split_once(':').expect("case kind");
        let seed: u64 = id.parse().expect("seed");
        buf.clear();
        match kind {
            "format" => cases::run_format_case(seed, false, &mut buf).expect("format"),
            "boxes" => cases::run_boxes_case(seed, false, &mut buf).expect("boxes"),
            "timeline" => cases::run_timeline_case(seed, false, &mut buf).expect("timeline"),
            "movie" => cases::run_movie_case(seed, false, &mut buf).expect("movie"),
            other => panic!("unknown case kind {other}"),
        }
        let actual = String::from_utf8(buf.clone()).expect("utf8");
        assert_eq!(actual.trim_end(), line, "mismatch on {case_id}");
        checked += 1;
    }
    assert!(checked >= 2551, "only {checked} cases");
}
