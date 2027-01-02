use telegram_document_text::markdown::{self, style};

fn runs(input: &[u8]) -> (String, Vec<(u32, u32, u16)>) {
    let doc = markdown::read(input, |_| None).0.expect("markdown");
    let text = String::from_utf8(doc.text).expect("utf8");
    let runs = doc.runs.iter().map(|run| (run.location, run.length, run.style)).collect();
    (text, runs)
}

#[test]
fn opener_floor_keeps_non_opening_closers_matching_earlier_openers() {
    let (text, spans) = runs(b"*a**b** c**");
    assert_eq!(text, "ab c*");
    assert_eq!(
        spans,
        vec![
            (0, 1, style::EMPHASIS),
            (1, 1, style::EMPHASIS | style::STRONG),
            (2, 2, style::EMPHASIS),
            (4, 1, 0),
        ]
    );
    let (text, _) = runs(b"**a*b* c*");
    assert_eq!(text, "*ab c");
    let (text, spans) = runs(b"*a**b**");
    assert_eq!(text, "*ab");
    assert_eq!(spans, vec![(0, 2, 0), (2, 1, style::STRONG)]);
}
