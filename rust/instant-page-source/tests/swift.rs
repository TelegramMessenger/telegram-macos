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

fn link<'a>(target: &'a str, webpage_id: &'a str) -> Link<'a> {
    Link { target, webpage_id, misnamed: false, contact: false, partial: false }
}

fn field<'v, 'a>(fields: &'v Fields<'a>, key: &str) -> Option<&'v Value<'a>> {
    fields.0.iter().find(|(name, _)| *name == key).map(|(_, value)| value)
}

fn string(value: &str) -> Value<'_> {
    Value::String(value.into())
}

#[test]
fn equivalent_links_join_and_keep_the_first_block() {
    let part = |target, page| Text::Link(Link { misnamed: true, ..link(target, page) }, Box::new(Text::Plain("x")));
    let first = Text::Parts(vec![part("é", "1:1"), part("e\u{301}", "1:2")]);
    let runs = runs(&first).unwrap();
    let [Value::Record(run)] = &runs.values[..] else { panic!() };
    assert_eq!(field(run, "text"), Some(&string("xx")));
    assert_eq!(field(run, "link"), Some(&string("e\u{301}")));
    let blocks = [Block::Text(Paragraph::Body, first), Block::Text(Paragraph::Body, part("é", "1:3"))];
    let Value::Record(page) = document(&blocks).unwrap() else { panic!() };
    assert_eq!(field(&page, "links"), Some(&Value::Record([("é", string("1:2"))].into())));
    assert_eq!(field(&page, "misnamed"), Some(&Value::List(vec![string("é")])));
}

#[test]
fn refuses_excessive_nesting() {
    let mut blocks = vec![Block::Divider];
    let mut text = Text::Plain("a");
    for depth in 0..=MAXIMUM_DEPTH {
        assert!(document(&blocks).is_ok() && runs(&text).is_ok(), "{depth}");
        blocks = vec![Block::Details { title: Text::Empty, expanded: true, children: blocks }];
        text = Text::Styled(Style::Bold, Box::new(text));
    }
    assert_eq!(document(&blocks), Err(TooDeep));
    assert!(runs(&text).is_err());
}

#[test]
fn the_path_of_every_row_counts_against_the_byte_limit() {
    let nested = |rows| {
        (0..MAXIMUM_DEPTH).fold((0..rows).map(|_| Block::Divider).collect::<Vec<_>>(), |children, _| {
            vec![Block::Details { title: Text::Empty, expanded: true, children }]
        })
    };
    assert!(document(&nested(1_000)).is_ok());
    assert_eq!(document(&nested(10_000)), Err(TooDeep));
}

#[test]
fn nested_formatting_is_scoped_and_emoji_split_runs() {
    use Style::{Bold, Script};
    use Text::{Emoji, Parts, Plain, Styled};
    use Value::{Bool, Int, Record};
    let styled = |style, text| Styled(style, Box::new(text));
    let text = Parts(vec![
        styled(
            Bold,
            Parts(vec![
                Plain("a"),
                styled(Script, Plain("")),
                styled(Bold, Plain("b")),
                styled(Script, Parts(vec![Plain("c"), styled(Script, Plain("d")), Plain("e")])),
                Plain("f"),
                Emoji(7, ""),
                Plain("g"),
            ]),
        ),
        Plain("h"),
    ]);
    let bold = ("bold", Bool(true));
    let leaf = |s| ("text", string(s));
    let script = |s, depth| Record(Fields::from([leaf(s), bold.clone(), ("script", Int(depth))]));
    assert_eq!(
        runs(&text).unwrap().values,
        [
            Record(Fields::from([leaf("ab"), bold.clone()])),
            script("c", 1),
            script("d", 2),
            script("e", 1),
            Record(Fields::from([leaf("f"), bold.clone()])),
            Record(Fields::from([leaf(" "), bold.clone(), ("emoji", string("7"))])),
            Record(Fields::from([leaf("g"), bold])),
            Record(Fields::from([leaf("h")])),
        ]
    );
    assert_eq!(text.plain(), "abcdefgh");
}

#[test]
fn nested_links_restore_the_outer_target_and_flags() {
    let inner = Text::Link(link("inner", "9:1"), Box::new(Text::Plain("b")));
    let parts = Text::Parts(vec![Text::Plain("a"), inner, Text::Plain("c")]);
    let text = Text::Link(Link { contact: true, ..link("outer", "") }, Box::new(parts));
    let runs = runs(&text).unwrap();
    let [Value::Record(a), Value::Record(b), Value::Record(c)] = &runs.values[..] else { panic!() };
    for outer in [a, c] {
        assert_eq!(field(outer, "link"), Some(&string("outer")));
        assert_eq!(field(outer, "contact"), Some(&Value::Bool(true)));
        assert_eq!(field(outer, "instant"), None);
    }
    assert_eq!(field(b, "link"), Some(&string("inner")));
    assert_eq!(field(b, "contact"), Some(&Value::Bool(true)));
    assert_eq!(field(b, "instant"), Some(&Value::Bool(true)));
}
