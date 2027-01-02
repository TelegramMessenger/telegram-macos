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
    use Style::{Bold, Superscript};
    use Text::{Emoji, Parts, Plain, Styled};
    use Value::{Bool, Int, Record};
    let styled = |style, text| Styled(style, Box::new(text));
    let text = Parts(vec![
        styled(
            Bold,
            Parts(vec![
                Plain("a"),
                styled(Superscript, Plain("")),
                styled(Bold, Plain("b")),
                styled(Superscript, Parts(vec![Plain("c"), styled(Superscript, Plain("d")), Plain("e")])),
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

fn scripted<'a>(style: Style, text: &'a str) -> Text<'a> {
    Text::Styled(style, Box::new(Text::Plain(text)))
}

fn shown(text: &Text<'_>) -> Vec<(String, bool)> {
    let runs = runs(text).unwrap();
    let mut shown = Vec::new();
    for value in &runs.values {
        let Value::Record(run) = value else { panic!() };
        let Some(Value::String(text)) = field(run, "text") else { panic!() };
        shown.push((text.to_string(), field(run, "script").is_some()));
    }
    shown
}

fn one(text: &str) -> Vec<(String, bool)> {
    vec![(text.into(), false)]
}

#[test]
fn raised_and_lowered_digits_keep_their_meaning() {
    use Style::{Subscript, Superscript};
    use Text::{Parts, Plain};
    let power = Parts(vec![Plain("10"), scripted(Superscript, "6")]);
    assert_eq!(shown(&power), one("10⁶"));
    let water = Parts(vec![Plain("H"), scripted(Subscript, "2"), Plain("O")]);
    assert_eq!(shown(&water), one("H₂O"));
    let both = Parts(vec![Plain("x"), scripted(Subscript, "1"), scripted(Superscript, "n+1")]);
    assert_eq!(shown(&both), one("x₁ⁿ⁺¹"));
    let ends = Parts(vec![scripted(Superscript, "(-1)"), Plain(" m"), scripted(Superscript, "2")]);
    assert_eq!(shown(&ends), one("⁽⁻¹⁾ m²"));
}

#[test]
fn raised_digits_work_inside_bold_and_links() {
    use Style::{Bold, Superscript};
    let bold = Text::Styled(Bold, Box::new(Text::Parts(vec![Text::Plain("m"), scripted(Superscript, "2")])));
    assert_eq!(shown(&bold), one("m²"));
    let note = Text::Link(link("note", ""), Box::new(Text::Plain("1")));
    assert_eq!(shown(&Text::Styled(Superscript, Box::new(note))), one("¹"));
}

#[test]
fn letters_without_a_raised_form_stay_small() {
    use Style::{Subscript, Superscript};
    for (style, text) in [(Superscript, "er"), (Superscript, "[1]"), (Superscript, "TM"), (Subscript, "n")] {
        assert_eq!(shown(&scripted(style, text)), [(text.to_string(), true)]);
    }
    let twice = Text::Styled(Superscript, Box::new(scripted(Superscript, "2")));
    assert_eq!(shown(&twice), [("2".to_string(), true)]);
    assert_eq!(shown(&Text::Plain("106")), one("106"));
}

fn small(text: &str) -> Vec<(String, bool)> {
    vec![(text.into(), true)]
}

fn joined(text: &Text<'_>) -> (String, Vec<bool>) {
    let shown = shown(text);
    let mut sizes: Vec<bool> = shown.iter().map(|run| run.1).collect();
    sizes.dedup();
    (shown.into_iter().map(|run| run.0).collect(), sizes)
}

#[test]
fn a_raised_group_in_parts_changes_whole_or_not_at_all() {
    use Style::{Bold, Subscript, Superscript};
    use Text::{Empty, Parts, Plain};
    let raised = |parts| Text::Styled(Superscript, Box::new(Parts(parts)));
    let bold = |text| Text::Styled(Bold, Box::new(Plain(text)));
    let linked = |text| Text::Link(link("note", ""), Box::new(Plain(text)));
    for parts in [vec![Plain("x"), Plain("+1")], vec![bold("x"), Plain("+1")]] {
        assert_eq!(joined(&raised(parts)), ("x+1".into(), vec![true]));
    }
    let note = raised(vec![Plain("["), linked("1"), Plain("]")]);
    assert_eq!(joined(&note), ("[1]".into(), vec![true]));
    let nested = raised(vec![Plain("1"), scripted(Superscript, "2")]);
    assert_eq!(joined(&nested), ("12".into(), vec![true]));
    let emoji = raised(vec![Plain("2"), Text::Emoji(7, "a")]);
    assert_eq!(joined(&emoji), ("2a".into(), vec![true]));
    let power = raised(vec![bold("−"), linked("1"), Empty, Plain("2")]);
    assert_eq!(joined(&power), ("⁻¹²".into(), vec![false]));
    let two = Parts(vec![raised(vec![Plain("x"), Plain("1")]), raised(vec![Plain("2")]), Plain(" CO"), scripted(Subscript, "2")]);
    assert_eq!(shown(&two), [("x1".to_string(), true), ("² CO₂".to_string(), false)]);
    assert_eq!(shown(&raised(vec![Plain("1"), Plain("er")])), small("1er"));
    assert_eq!(shown(&raised(vec![Empty])), []);
}
