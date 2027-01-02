use telegram_instant_page_source::{
    Block, Caption, Item, ItemBody, Link, Paragraph, Style, Text, TooDeep, Value, document, runs,
};

fn get<'a>(value: &'a Value<'_>, key: &str) -> &'a Value<'a> {
    let Value::Record(fields) = value else { panic!("expected a record") };
    &fields.0.iter().find(|(name, _)| *name == key).unwrap().1
}

fn list<'a>(value: &'a Value<'_>) -> &'a [Value<'a>] {
    let Value::List(items) = value else { panic!("expected a list") };
    items
}

fn paragraph(text: &str) -> Block<'_> {
    Block::Text(Paragraph::Body, Text::Plain(text))
}

fn section<'a>(title: &'a str, children: Vec<Block<'a>>) -> Block<'a> {
    Block::Details { title: Text::Plain(title), children, expanded: false }
}

fn path(row: &Value<'_>) -> Vec<i64> {
    list(get(row, "path"))
        .iter()
        .filter_map(|ancestor| {
            if get(ancestor, "kind") != &Value::String("details".into()) {
                return None;
            }
            let Value::Int(index) = get(ancestor, "details") else { panic!() };
            Some(*index)
        })
        .collect()
}

fn text<'a>(runs: &'a Value<'_>) -> &'a str {
    let Value::String(s) = get(&list(runs)[0], "text") else { panic!() };
    s
}

#[test]
fn collapsed_quote_keeps_the_fourth_paragraph_and_caption_for_expansion() {
    let paragraphs = ["First paragraph", "Second paragraph", "Third paragraph", "Hidden fourth paragraph"];
    let input = [Block::Quote {
        children: paragraphs.map(paragraph).into(),
        caption: Text::Plain("Attribution"),
        collapsed: true,
    }];
    let doc = document(&input).unwrap();
    assert_eq!(get(&doc, "partial"), &Value::Bool(false));
    let quote = &list(get(&doc, "blocks"))[0];
    assert_eq!(get(quote, "collapsed"), &Value::Bool(true));
    assert_eq!(list(get(quote, "parts")).iter().map(text).collect::<Vec<_>>(), paragraphs);
    assert_eq!(text(get(quote, "caption")), "Attribution");
}

#[test]
fn nested_collapsed_quotes_reserve_both_indices_before_the_following_disclosure() {
    let quote = |child| Block::Quote { children: vec![child], caption: Text::Empty, collapsed: true };
    let input = [quote(quote(paragraph("Nested quote"))), section("Following disclosure", vec![])];
    let doc = document(&input).unwrap();
    assert_eq!(get(&doc, "partial"), &Value::Bool(false));
    let rows = list(get(&doc, "blocks"));
    assert_eq!(rows.len(), 2);
    let outer = &list(get(&rows[0], "path"))[0];
    assert_eq!(get(outer, "kind"), &Value::String("quote".into()));
    assert_eq!(get(outer, "disclosure"), &Value::Int(0));
    assert_eq!(get(&rows[0], "disclosure"), &Value::Int(1));
    assert_eq!(text(&list(get(&rows[0], "parts"))[0]), "Nested quote");
    assert_eq!(get(&rows[1], "disclosure"), &Value::Int(2));
    assert_eq!(get(&rows[1], "details"), &Value::Int(0));
}

#[test]
fn only_the_inline_disclosure_sequence_includes_folded_quotes() {
    let quote = |collapsed| Block::Quote { children: vec![paragraph("First")], caption: Text::Empty, collapsed };
    let input = [quote(false), quote(true), section("Following disclosure", vec![paragraph("Child")])];
    let doc = document(&input).unwrap();
    let rows = list(get(&doc, "blocks"));
    assert_eq!(get(&rows[1], "disclosure"), &Value::Int(0));
    assert_eq!(get(&rows[2], "disclosure"), &Value::Int(1));
    let parent = &list(get(&rows[3], "path"))[0];
    assert_eq!(get(parent, "disclosure"), &Value::Int(1));
    assert_eq!(get(parent, "details"), &Value::Int(0));
}

#[test]
fn unsupported_quote_children_still_use_the_message_renderer() {
    let quote = |children, caption| Block::Quote { children, caption, collapsed: true };
    let folded = || quote(vec![paragraph("Nested quote")], Text::Empty);
    for block in [
        quote(vec![folded(), paragraph("Sibling")], Text::Empty),
        quote(vec![folded()], Text::Plain("Outer caption")),
        quote(vec![quote(vec![folded()], Text::Empty)], Text::Empty),
        quote(vec![quote(vec![Block::Divider], Text::Empty)], Text::Empty),
    ] {
        let input = [block];
        assert_eq!(get(&document(&input).unwrap(), "partial"), &Value::Bool(true));
    }
}

#[test]
fn details_keep_the_bold_body_behind_the_section_path() {
    let body = Text::Styled(Style::Bold, Box::new(Text::Plain("before quoted passage after")));
    let input = [section("Section", vec![Block::Text(Paragraph::Body, body)])];
    let doc = document(&input).unwrap();
    let rows = list(get(&doc, "blocks"));
    assert_eq!(get(&rows[0], "expanded"), &Value::Bool(false));
    assert_eq!(path(&rows[1]), [0]);
    let runs = get(&rows[1], "runs");
    assert_eq!(text(runs), "before quoted passage after");
    assert_eq!(get(&list(runs)[0], "bold"), &Value::Bool(true));
}

#[test]
fn nested_parents_have_distinct_paths_from_the_other_section() {
    for (deep, title, other) in [("deep quote", "Unrelated", "other text"), ("target", "Other", "already open")] {
        let input =
            [section("Outer", vec![section("Inner", vec![paragraph(deep)])]), section(title, vec![paragraph(other)])];
        let doc = document(&input).unwrap();
        let rows = list(get(&doc, "blocks"));
        assert_eq!(path(&rows[1]), [0]);
        assert_eq!(path(&rows[2]), [0, 1]);
        assert_eq!(text(get(&rows[2], "runs")), deep);
        assert!(path(&rows[3]).is_empty());
        assert_eq!(path(&rows[4]), [2]);
        assert_eq!(text(get(&rows[4], "runs")), other);
    }
}

fn unordered(child: Block<'_>) -> Block<'_> {
    Block::List { ordered: false, items: vec![Item { number: "", checked: None, body: ItemBody::Blocks(vec![child]) }] }
}

#[test]
fn nested_details_in_a_list_reserve_a_sibling_index() {
    let input = [
        section("Outer", vec![unordered(section("Inner", vec![paragraph("target")]))]),
        section("Sibling", vec![paragraph("sibling")]),
    ];
    let doc = document(&input).unwrap();
    let rows = list(get(&doc, "blocks"));
    let details: Vec<_> = rows.iter().filter(|row| get(row, "kind") == &Value::String("details".into())).collect();
    assert_eq!(details.len(), 3);
    assert_eq!(path(details[1]), [0]);
    assert_eq!(get(details[2], "details"), &Value::Int(2));
    assert!(path(details[2]).is_empty());
}

#[test]
fn nested_lists_keep_all_markers_or_refuse_the_whole_document() {
    let nested = |n| (0..n).fold(paragraph("פריט"), |block, _| unordered(block));
    let input: Vec<_> = (0..50).map(|_| nested(16)).collect();
    let doc = document(&input).unwrap();
    let rows = list(get(&doc, "blocks"));
    assert_eq!(rows.iter().filter(|row| get(row, "kind") == &Value::String("item".into())).count(), 800);
    assert_eq!(document(&[nested(500)]), Err(TooDeep));
}

#[test]
fn marks_cards_and_dates_have_no_link() {
    for input in [
        Text::Styled(Style::Card, Box::new(Text::Plain("4242"))),
        Text::Plain("noon"),
        Text::Styled(Style::Marked, Box::new(Text::Plain("m"))),
    ] {
        let output = runs(&input).unwrap();
        assert_eq!(output.values.len(), 1);
        let Value::Record(run) = &output.values[0] else { panic!() };
        assert!(!run.0.iter().any(|(name, _)| *name == "link"));
    }
}

#[test]
fn cover_caption_and_visual_groups_keep_their_gallery_order_and_urls() {
    let caption = || Caption { text: Text::Plain("Caption"), credit: Text::Plain("Credit") };
    let photo = || Block::Image {
        drawing: 0,
        picture: 1,
        size: (120, 80),
        url: Some("https://example.com"),
        webpage_id: "",
        caption: caption(),
    };
    for (input, cover) in [([Block::Cover(Box::new(photo()))], true), ([photo()], false)] {
        let doc = document(&input).unwrap();
        let row = &list(get(&doc, "blocks"))[0];
        assert_eq!(get(row, "cover"), &Value::Bool(cover));
        assert_eq!(text(get(row, "caption")), "Caption");
        assert_eq!(text(get(row, "credit")), "Credit");
    }
    let input = [
        Block::Collage(vec![photo(), Block::Divider], caption()),
        Block::Slideshow(vec![photo(), Block::Divider], caption()),
    ];
    let doc = document(&input).unwrap();
    let blocks = list(get(&doc, "blocks"));
    assert_eq!(list(get(&doc, "gallery")), [Value::Int(1), Value::Int(1)]);
    let collage = &list(get(&blocks[0], "tiles"))[0];
    let slide = get(&list(get(&blocks[1], "slides"))[0], "tile");
    for (index, tile) in [(0, collage), (1, slide)] {
        assert_eq!(get(tile, "index"), &Value::Int(index));
        assert_eq!(get(tile, "url"), &Value::String("https://example.com".into()));
    }
}

#[test]
fn a_link_never_spills_into_the_following_period() {
    for (label, target, contact) in [
        ("mail", "mailto:name@example.com", true),
        ("phone", "tel:+123", true),
        ("https://example.com", "https://example.com", false),
        ("name@example.com", "mailto:name@example.com", false),
        ("+123", "tel:+123", false),
        ("@name", "@name", false),
        ("name", "tg://user?id=123", false),
        ("#tag", "#tag", false),
        ("/start", "/start", false),
        ("$USD", "$USD", false),
    ] {
        let link = Link { target, webpage_id: "", misnamed: false, contact, partial: false };
        let input = Text::Parts(vec![Text::Link(link, Box::new(Text::Plain(label))), Text::Plain(".")]);
        let output = runs(&input).unwrap();
        let [first, Value::Record(last)] = output.values.as_slice() else { panic!("{label}") };
        assert_eq!(get(first, "link"), &Value::String(target.into()));
        if contact {
            assert_eq!(get(first, "contact"), &Value::Bool(true));
        }
        assert_eq!(last.0, [("text", Value::String(".".into()))]);
    }
}
