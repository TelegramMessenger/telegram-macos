mod common;

use telegram_instant_page_source::*;

#[test]
fn matches_swift() {
    let fixtures = include_str!("swift.txt");
    assert_eq!(fixtures.lines().count(), 350);
    for line in fixtures.lines() {
        let (seed, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(seed.parse().unwrap()), expected, "case {seed}");
    }
}

#[test]
fn equivalent_links_join_and_keep_the_first_block() {
    let link = |target, page| {
        Part::Link(
            Link::Url { target, webpage: Some(page), site: Some("example.org"), labels: &[Some("other.org")] },
            vec![Part::Text("x")],
        )
    };
    let first = Text::Rich { plain: "xx", parts: vec![link("é", "1:1"), link("e\u{301}", "1:2")] };
    let second = Text::Rich { plain: "x", parts: vec![link("é", "1:3")] };
    let runs = runs(&first).unwrap();
    let [Value::Record(run)] = &runs.values[..] else { panic!() };
    assert_eq!(run["text"], Value::String("xx".into()));
    assert_eq!(run["link"], Value::String("e\u{301}".into()));
    let blocks = [Block::Text(Paragraph::Body, first), Block::Text(Paragraph::Body, second)];
    let media = common::media(0);
    let source = document(&blocks, &media, false).unwrap();
    assert_eq!(source.links, [("é".into(), "1:2".into())].into());
    assert_eq!(source.misnamed_links, ["é".into()].into());
}

#[test]
fn refuses_nonfinite_dimensions() {
    for width in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        let blocks =
            [Block::Map { latitude: 0., longitude: 0., zoom: 1, size: (width, 10.), caption: Caption::default() }];
        assert!(matches!(document(&blocks, &common::media(0), false), Err(Refusal::InvalidSize)));
    }
}

#[test]
fn refuses_excessive_nesting() {
    let mut blocks = vec![Block::Divider];
    let mut parts = vec![Part::Text("a")];
    for _ in 0..129 {
        blocks = vec![Block::Details { title: Text::Empty, expanded: true, children: blocks }];
        parts = vec![Part::Styled(Style::Bold, parts)];
    }
    assert!(matches!(document(&blocks, &common::media(0), false), Err(Refusal::Nesting)));
    assert!(matches!(runs(&Text::Rich { plain: "a", parts }), Err(Refusal::Nesting)));
}
