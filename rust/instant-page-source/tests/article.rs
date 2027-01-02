use telegram_instant_page_source::{
    Article, Block, Caption, Fields, Item, ItemBody, Link, Paragraph, Style, Text, TooDeep, Value, document, inline_document, runs,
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
fn inline_groups_keep_their_own_items_and_disclosures() {
    let quote = |child| Block::Quote { children: vec![child], caption: Text::Plain("credit"), collapsed: true };
    let items = vec![
        Item {
            number: "7",
            checked: None,
            body: ItemBody::Blocks(vec![paragraph("first"), section("next", vec![paragraph("inside")])]),
        },
        Item { number: "", checked: Some(false), body: ItemBody::Text(Text::Plain("last")) },
    ];
    let blocks = [
        quote(quote(quote(Block::List { ordered: true, items }))),
        Block::Text(Paragraph::Thinking, Text::Plain("hm")),
        section("after", vec![]),
    ];
    let doc = inline_document(&blocks).unwrap();
    assert_eq!(get(&doc, "partial"), &Value::Bool(false));
    let rows = list(get(&doc, "blocks"));
    assert_eq!(rows.len(), 3);
    let mut group = &rows[0];
    for i in 0..3 {
        assert_eq!(get(group, "disclosure"), &Value::Int(i));
        assert_eq!(get(group, "summary"), &Value::String("…".into()));
        assert_eq!(text(get(group, "caption")), "credit");
        group = &list(get(group, "children"))[0];
    }
    let items = list(get(group, "children"));
    let body = list(get(&items[0], "children"));
    assert_eq!(text(get(&body[0], "runs")), "first");
    assert_eq!(get(&body[1], "disclosure"), &Value::Int(3));
    assert_eq!(text(get(&items[1], "runs")), "last");
    assert_eq!(get(&items[1], "checked"), &Value::Bool(false));
    assert_eq!(get(&rows[1], "style"), &Value::String("thinking".into()));
    assert_eq!(get(&rows[2], "disclosure"), &Value::Int(4));
}

#[test]
fn inline_groups_refuse_excessive_depth_and_never_clear_a_missing_child() {
    let nested = (0..17).fold(paragraph("tail"), |child, _| section("level", vec![child]));
    assert_eq!(inline_document(&[nested]), Err(TooDeep));
    let broken = [section("outer", vec![paragraph("visible"), Block::Unsupported])];
    assert_eq!(get(&inline_document(&broken).unwrap(), "partial"), &Value::Bool(true));
}

#[test]
fn a_partial_reader_quote_keeps_the_original_blocks_for_an_inline_preview() {
    let input = [paragraph("Before"), Block::Quote {
        children: vec![Block::Text(Paragraph::Heading(3), Text::Plain("Inside")), paragraph("Body")],
        caption: Text::Plain("Source"), collapsed: false,
    }];
    let doc = document(&input).unwrap();
    assert_eq!(get(&doc, "partial"), &Value::Bool(true));
    let rows = list(get(&doc, "blocks"));
    assert_eq!(get(&rows[0], "inlineComplete"), &Value::Bool(true));
    let styles = list(get(&rows[1], "partStyles"));
    assert_eq!(get(&styles[0], "level"), &Value::Int(3));
    assert_eq!(get(&styles[1], "style"), &Value::String("paragraph".into()));
    assert_eq!(list(get(&rows[1], "parts")).iter().map(text).collect::<Vec<_>>(), ["Inside", "Body"]);
    assert_eq!(text(get(&rows[1], "caption")), "Source");
}

#[test]
fn only_the_inline_surface_can_request_shaped_runs_for_a_cell_or_paragraph() {
    let blocks = [
        Block::Text(Paragraph::Body, Text::Indexed(17, Box::new(Text::Button(Box::new(Text::Plain("Tap")))))),
        Block::Table { table: 0, title: Text::Empty, cells: vec![Text::Formula("x"), Text::Image(""), Text::Plain("plain"), Text::Empty] },
    ];
    assert_eq!(get(&document(&blocks).unwrap(), "partial"), &Value::Bool(true));
    let doc = inline_document(&blocks).unwrap();
    assert_eq!(get(&doc, "partial"), &Value::Bool(false));
    let first = &list(get(&doc, "blocks"))[0];
    assert_eq!(get(&list(get(first, "runs"))[0], "needsShape"), &Value::Bool(true));
    assert_eq!(get(&list(get(first, "runs"))[0], "source"), &Value::Int(17));
    let cells = list(&list(&list(get(&doc, "tables"))[0])[2]);
    for cell in &cells[..3] {
        assert_eq!(get(&list(cell)[0], "needsShape"), &Value::Bool(true));
    }
    assert!(list(&cells[3]).is_empty());
    let reader = document(&blocks).unwrap();
    let cells = list(&list(&list(get(&reader, "tables"))[0])[2]);
    assert_eq!(text(&cells[2]), "plain");
    let bad = Text::Link(Link { target: "x", webpage_id: "", misnamed: false, contact: false, partial: true }, Box::new(Text::Image("")));
    assert_eq!(get(&inline_document(&[Block::Text(Paragraph::Body, Text::Indexed(4, Box::new(bad)))]).unwrap(), "partial"), &Value::Bool(true));
}

#[test]
fn preview_emoji_preserve_original_utf16_ranges_in_paragraphs_and_cells() {
    let blocks = [
        Block::Text(Paragraph::Body, Text::Indexed(9, Box::new(Text::Emoji(7, "🙂")))),
        Block::Table { table: 0, title: Text::Empty, cells: vec![Text::Emoji(8, "🙂")] },
    ];
    let doc = inline_document(&blocks).unwrap();
    let first = &list(get(&doc, "blocks"))[0];
    assert_eq!(get(&list(get(first, "runs"))[0], "source"), &Value::Int(9));
    let cells = list(&list(&list(get(&doc, "tables"))[0])[2]);
    assert_eq!(get(&list(&cells[0])[0], "needsShape"), &Value::Bool(true));
    let reader = document(&blocks).unwrap();
    let first = &list(get(&reader, "blocks"))[0];
    assert_eq!(text(get(first, "runs")), "🙂");
}

#[test]
fn a_styled_quote_cannot_authorize_omitting_another_block_or_attachment() {
    for other in [Block::Unsupported, Block::Text(Paragraph::Body, Text::Button(Box::new(Text::Plain("Pay")))),
        Block::Text(Paragraph::Body, Text::Formula("x")), Block::Text(Paragraph::Body, Text::Image(""))] {
        let input = [Block::Quote {
            children: vec![Block::Text(Paragraph::Header, Text::Plain("Title"))], caption: Text::Empty, collapsed: true,
        }, other];
        let doc = document(&input).unwrap();
        assert_eq!(get(&doc, "partial"), &Value::Bool(true));
        let Value::Record(first) = &list(get(&doc, "blocks"))[0] else { panic!() };
        assert!(!first.0.iter().any(|(key, _)| *key == "inlineComplete"));
    }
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
        spoiler: false,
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
fn a_spoiler_picture_and_video_keep_the_flag_on_their_tiles() {
    let caption = || Caption { text: Text::Empty, credit: Text::Empty };
    let input = [
        Block::Image {
            drawing: 0,
            picture: 1,
            size: (120, 80),
            url: None,
            webpage_id: "",
            caption: caption(),
            spoiler: true,
        },
        Block::Video {
            drawing: 0,
            picture: 2,
            size: Some((120, 80)),
            file: 3,
            autoplay: false,
            caption: caption(),
            spoiler: true,
        },
    ];
    let doc = document(&input).unwrap();
    for row in list(get(&doc, "blocks")) {
        assert_eq!(get(get(row, "tile"), "spoiler"), &Value::Bool(true));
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

const NONE: Option<Value<'static>> = None;
const NULL: Option<Value<'static>> = Some(Value::Null);

fn word(text: &str) -> Option<Value<'_>> {
    Some(Value::String(text.into()))
}

fn number(value: i64) -> Option<Value<'static>> {
    Some(Value::Int(value))
}

fn flag(value: bool) -> Option<Value<'static>> {
    Some(Value::Bool(value))
}

fn blocks<'a>(page: &'a Value<'_>) -> &'a [Value<'a>] {
    list(get(page, "blocks"))
}

fn column<'a>(rows: &'a [Value<'_>], key: &str) -> Vec<Option<Value<'a>>> {
    let find = |row: &'a Value<'_>| {
        let Value::Record(fields) = row else { panic!("expected a record") };
        fields.0.iter().find(|(name, _)| *name == key).map(|(_, value)| value.clone())
    };
    rows.iter().map(find).collect()
}

fn kinds<'a>(page: &'a Value<'_>) -> Vec<&'a str> {
    let kind = |row| {
        let Value::String(kind) = get(row, "kind") else { panic!() };
        kind.as_ref()
    };
    blocks(page).iter().map(kind).collect()
}

fn plain(runs: &Value<'_>) -> String {
    let text = |run| {
        let Value::String(text) = get(run, "text") else { panic!() };
        text.as_ref()
    };
    list(runs).iter().map(text).collect()
}

fn ancestors<'a>(row: &'a Value<'_>, key: &str) -> Vec<Option<Value<'a>>> {
    column(list(get(row, "path")), key)
}

fn item<'a>(number: &'a str, checked: Option<bool>, body: ItemBody<'a>) -> Item<'a> {
    Item { number, checked, body }
}

fn line(text: &str) -> ItemBody<'_> {
    ItemBody::Text(Text::Plain(text))
}

fn linked<'a>(text: &'a str, target: &'a str, webpage_id: &'a str) -> Text<'a> {
    Text::Link(
        Link { target, webpage_id, misnamed: false, contact: false, partial: false },
        Box::new(Text::Plain(text)),
    )
}

fn anchored<'a>(name: &'a str, text: Text<'a>) -> Text<'a> {
    Text::Anchor(name, Box::new(text))
}

fn anchor<'a>(name: &'a str, block: &'a str, empty: bool) -> (&'a str, Value<'a>) {
    (name, Value::Record([("block", Value::String(block.into())), ("empty", Value::Bool(empty))].into()))
}

#[test]
fn an_empty_page_and_empty_blocks_make_no_content() {
    let empty = document(&[]).unwrap();
    for key in ["blocks", "lists", "drawn"] {
        assert_eq!(get(&empty, key), &Value::List(vec![]), "{key}");
    }
    for key in ["links", "anchors"] {
        assert_eq!(get(&empty, key), &Value::Record(Fields::default()), "{key}");
    }
    assert_eq!(get(&empty, "partial"), &Value::Bool(false));
    let input = [
        Block::Text(Paragraph::Body, Text::Empty),
        Block::Text(Paragraph::Body, Text::Parts(vec![Text::Empty, Text::Plain("")])),
        Block::List { items: vec![], ordered: true },
        Block::Author(Text::Empty, 0),
        Block::Collage(vec![], Caption::default()),
        Block::Slideshow(vec![], Caption::default()),
        paragraph("last"),
    ];
    let blank = document(&input).unwrap();
    assert_eq!(kinds(&blank), ["text", "text", "text"]);
    assert_eq!(column(blocks(&blank), "id"), [word("block_0"), word("block_1"), word("block_2")]);
    assert_eq!(column(blocks(&blank), "upper")[2], word(""));
    assert_eq!(column(blocks(&blank), "after")[2], word("media"));
    assert_eq!(get(&blank, "lists"), &Value::List(vec![]));
}

#[test]
fn author_and_date_remember_the_text_above() {
    let input = [
        Block::Text(Paragraph::Subtitle, Text::Plain("Above")),
        Block::Author(Text::Plain("Author"), 0),
        Block::Author(Text::Empty, 77),
    ];
    let page = document(&input).unwrap();
    assert_eq!(kinds(&page), ["text", "authorDate", "authorDate"]);
    assert_eq!(column(blocks(&page), "previous"), [NONE, word("Above"), word("Author")]);
    assert_eq!(column(blocks(&page), "date"), [NONE, number(0), number(77)]);
}

#[test]
fn anchors_keep_their_first_block_and_skip_empty_names() {
    let input = [
        Block::Anchor("top"),
        Block::Text(Paragraph::Body, anchored("text", Text::Plain("text"))),
        Block::Text(Paragraph::Body, anchored("mark", Text::Empty)),
        Block::Anchor("text"),
        Block::Anchor(""),
    ];
    let page = document(&input).unwrap();
    assert_eq!(kinds(&page), ["anchor", "text", "text", "anchor", "anchor"]);
    let anchors = [anchor("top", "block_0", true), anchor("text", "block_1", false), anchor("mark", "block_2", true)];
    assert_eq!(get(&page, "anchors"), &Value::Record(anchors.into()));
}

#[test]
fn lists_number_their_items_and_nested_blocks_point_at_them() {
    let deep = Block::List { items: vec![item("a", Some(false), line("deep"))], ordered: true };
    let items = vec![
        item("1.", Some(true), line("one")),
        item("", None, line("two")),
        item("", None, ItemBody::Blocks(vec![paragraph("three"), Block::Divider, deep])),
        item("", None, ItemBody::Blocks(vec![])),
    ];
    let input = [Block::List { items, ordered: true }];
    let page = document(&input).unwrap();
    let text = |text: &'static str| Value::String(text.into());
    assert_eq!(
        list(get(&page, "lists")),
        [Value::List(vec![text("1."), Value::Null, Value::Null, Value::Null]), Value::List(vec![text("a")])]
    );
    let rows = blocks(&page);
    assert_eq!(kinds(&page), ["item", "item", "item", "divider", "item", "item"]);
    assert_eq!(column(rows, "checked"), [flag(true), NULL, NULL, NONE, flag(false), NULL]);
    assert_eq!(column(rows, "continued"), [NONE, NONE, flag(true), NONE, NONE, flag(false)]);
    assert_eq!(column(rows, "index")[3], number(1));
    assert_eq!(column(rows, "upper")[3], word("paragraph"));
    assert_eq!(ancestors(&rows[4], "item"), [number(2)]);
    assert_eq!(ancestors(&rows[4], "kind"), [word("item")]);
    assert_eq!(plain(get(&rows[5], "runs")), " ");
    let input =
        [Block::List { items: vec![item("7.", Some(true), ItemBody::Blocks(vec![paragraph("one")]))], ordered: true }];
    let page = document(&input).unwrap();
    assert_eq!(list(get(&page, "lists")), [Value::List(vec![text("7.")])]);
    assert_eq!(column(blocks(&page), "checked"), [flag(true)]);
}

#[test]
fn a_list_item_holding_blocks_keeps_its_marker() {
    let nested = Block::List { items: vec![item("", None, line("nested"))], ordered: false };
    let code = Block::Code { text: Text::Plain("code"), language: "", tokens: None };
    let items = vec![
        item("", None, line("one")),
        item("", None, ItemBody::Blocks(vec![paragraph("two"), nested])),
        item("", None, ItemBody::Blocks(vec![code])),
    ];
    let input = [Block::List { items, ordered: true }];
    let page = document(&input).unwrap();
    let rows = blocks(&page);
    assert_eq!(kinds(&page), ["item", "item", "item", "item", "code"]);
    assert_eq!(column(rows, "list"), [number(0), number(0), number(1), number(0), NONE]);
    assert_eq!(column(rows, "item"), [number(0), number(1), number(0), number(2), NONE]);
    assert_eq!(column(rows, "continued"), [NONE, flag(true), NONE, flag(true), NONE]);
}

#[test]
fn quotes_keep_their_parts_and_caption() {
    let quote = |children, caption, collapsed| Block::Quote { children, caption, collapsed };
    let heading = Block::Text(Paragraph::Heading(3), Text::Plain("two"));
    let input = [
        quote(vec![paragraph("one"), heading], Text::Plain("by"), true),
        quote(vec![paragraph("text"), Block::Divider], Text::Plain("caption"), false),
        Block::PullQuote(Text::Plain("pull"), Text::Plain("who")),
    ];
    let page = document(&input).unwrap();
    let rows = blocks(&page);
    assert_eq!(kinds(&page), ["quote", "text", "divider", "text", "pullQuote"]);
    assert_eq!(list(get(&rows[0], "parts")).iter().map(plain).collect::<Vec<_>>(), ["one", "two"]);
    assert_eq!(plain(get(&rows[0], "caption")), "by");
    assert_eq!(get(&rows[0], "collapsed"), &Value::Bool(true));
    assert_eq!(column(rows, "style")[3], word("footer"));
    assert_eq!(ancestors(&rows[3], "kind"), [word("quote")]);
    assert_eq!(plain(get(&rows[4], "runs")), "pull");
    assert_eq!(plain(get(&rows[4], "caption")), "who");
    assert_eq!(get(&page, "partial"), &Value::Bool(true));
    let input = [quote(vec![paragraph("open")], Text::Empty, false)];
    assert_eq!(column(blocks(&document(&input).unwrap()), "collapsed"), [flag(false)]);
}

#[test]
fn a_quote_of_paragraphs_is_one_block_and_a_list_or_quote_inside_opens_it() {
    let quote = |children| Block::Quote { children, caption: Text::Empty, collapsed: false };
    let steps =
        Block::List { items: vec![item("", None, line("first")), item("", None, line("second"))], ordered: false };
    let input = [quote(vec![paragraph("Steps:"), steps, quote(vec![paragraph("nested")])])];
    let page = document(&input).unwrap();
    assert_eq!(kinds(&page), ["text", "item", "item", "quote"]);
    assert!(blocks(&page).iter().all(|row| list(get(row, "path")).len() == 1));
    let input = [quote(vec![paragraph("one"), paragraph("two")])];
    assert_eq!(kinds(&document(&input).unwrap()), ["quote"]);
}

#[test]
fn nested_details_number_themselves_in_reading_order() {
    let inner = section("inner", vec![paragraph("deep")]);
    let input = [
        Block::Details { title: Text::Plain("outer"), children: vec![inner], expanded: true },
        section("next", vec![]),
    ];
    let page = document(&input).unwrap();
    let rows = blocks(&page);
    assert_eq!(kinds(&page), ["details", "details", "text", "details"]);
    assert_eq!(column(rows, "details"), [number(0), number(1), NONE, number(2)]);
    assert_eq!(column(rows, "expanded"), [flag(true), flag(false), NONE, flag(false)]);
    assert_eq!(path(&rows[2]), [0, 1]);
}

#[test]
fn deep_nesting_keeps_the_path_of_every_level() {
    let open = |child, _| Block::Details { title: Text::Plain("level"), children: vec![child], expanded: true };
    let input = [(0..40).fold(paragraph("deep"), open)];
    let page = document(&input).unwrap();
    assert_eq!(blocks(&page).len(), 41);
    assert_eq!(path(&blocks(&page)[40]), (0..40).collect::<Vec<_>>());
}

#[test]
fn a_post_shows_its_author_blocks_and_caption() {
    let post = |author, avatar, text, credit| Block::Post {
        avatar,
        author,
        date: 5,
        children: vec![paragraph("post")],
        caption: Caption { text, credit },
    };
    let input = [
        post("Author", Some(0), Text::Plain("text"), Text::Plain("credit")),
        post("", Some(1), Text::Empty, Text::Empty),
        post("Author", None, Text::Empty, Text::Empty),
    ];
    let page = document(&input).unwrap();
    let rows = blocks(&page);
    assert_eq!(kinds(&page), ["post", "text", "text", "text", "post", "text", "post", "text"]);
    assert_eq!(get(get(&rows[0], "avatar"), "key"), &Value::String("avatar_0".into()));
    assert_eq!(get(&rows[0], "date"), &Value::Int(5));
    assert_eq!(ancestors(&rows[1], "kind"), [word("post")]);
    assert_eq!(get(&rows[2], "credited"), &Value::Bool(true));
    assert_eq!(get(&rows[3], "captioned"), &Value::Bool(true));
    assert_eq!(get(&rows[4], "avatar"), &Value::Null);
    assert_eq!(get(&rows[6], "avatar"), &Value::Null);
    let input = [post("Author", None, Text::Empty, Text::Plain("credit"))];
    let page = document(&input).unwrap();
    assert_eq!(column(blocks(&page), "style"), [NONE, word("paragraph"), word("credit")]);
    assert_eq!(get(&blocks(&page)[2], "captioned"), &Value::Bool(false));
}

#[test]
fn related_articles_keep_their_order_across_blocks() {
    let bare =
        || Article { photo: None, title: "", description: "", author: None, date: None, url: "", webpage_id: "0:0" };
    let full = Article {
        photo: Some(0),
        title: "A",
        description: "About",
        author: Some("Author"),
        date: Some(9),
        url: "https://example.com/a",
        webpage_id: "4:6",
    };
    let input = [Block::Related(Text::Plain("More"), vec![full, bare()]), Block::Related(Text::Empty, vec![bare()])];
    let page = document(&input).unwrap();
    let rows = blocks(&page);
    assert_eq!(kinds(&page), ["relatedHeader", "relatedArticle", "relatedArticle", "relatedHeader", "relatedArticle"]);
    assert_eq!(column(rows, "article"), [NONE, number(0), number(1), NONE, number(2)]);
    assert_eq!(column(rows, "item"), [NONE, number(0), number(1), NONE, number(0)]);
    for (key, first, second) in [
        ("webpageId", word("4:6"), word("0:0")),
        ("url", word("https://example.com/a"), word("")),
        ("title", word("A"), word("")),
        ("description", word("About"), word("")),
        ("author", word("Author"), NULL),
        ("date", number(9), NULL),
    ] {
        assert_eq!(column(&rows[1..3], key), [first, second], "{key}");
    }
    assert_eq!(get(get(&rows[1], "tile"), "kind"), &Value::String("cover".into()));
    assert_eq!(get(&rows[2], "tile"), &Value::Null);
}

#[test]
fn a_table_keeps_the_text_links_and_anchors_of_its_cells() {
    let cells =
        vec![linked("link", "https://example.com/cell", "1:2"), Text::Empty, anchored("cell", Text::Plain("x"))];
    let input = [
        Block::Table { table: 0, title: Text::Plain("Table"), cells },
        Block::Table { table: 1, title: Text::Empty, cells: vec![] },
    ];
    let page = document(&input).unwrap();
    assert_eq!(kinds(&page), ["table", "table"]);
    assert_eq!(plain(get(&blocks(&page)[0], "runs")), "Table");
    let [Value::List(first), Value::List(second)] = list(get(&page, "tables")) else { panic!() };
    assert_eq!(first[..2], [Value::String("block_0".into()), Value::Int(0)]);
    assert_eq!(list(&first[2]).iter().map(plain).collect::<Vec<_>>(), ["link", "", "x"]);
    assert_eq!(second[..], [Value::String("block_1".into()), Value::Int(1), Value::List(vec![])]);
    let links = [("https://example.com/cell", Value::String("1:2".into()))];
    assert_eq!(get(&page, "links"), &Value::Record(links.into()));
    assert_eq!(get(&page, "anchors"), &Value::Record([anchor("cell", "block_0", false)].into()));
}

#[test]
fn the_first_block_decides_which_article_a_link_opens() {
    let input = ["1:1", "1:2"].map(|id| Block::Text(Paragraph::Body, linked("link", "https://example.com", id)));
    let links = [("https://example.com", Value::String("1:1".into()))];
    assert_eq!(get(&document(&input).unwrap(), "links"), &Value::Record(links.into()));
}

#[test]
fn equal_neighbours_join_and_custom_emoji_stays_alone() {
    let bold = |text| Text::Styled(Style::Bold, Box::new(Text::Plain(text)));
    let run = |text: &'static str| ("text", Value::String(text.into()));
    let emoji = |text, file: &'static str| Value::Record([run(text), ("emoji", Value::String(file.into()))].into());
    let input =
        Text::Parts(vec![Text::Plain("a"), Text::Empty, Text::Plain("b"), bold("c"), bold("d"), Text::Plain("e")]);
    assert_eq!(
        runs(&input).unwrap().values,
        [
            Value::Record([run("ab")].into()),
            Value::Record([run("cd"), ("bold", Value::Bool(true))].into()),
            Value::Record([run("e")].into()),
        ]
    );
    let input = Text::Parts(vec![Text::Emoji(7, "🙂"), Text::Emoji(7, "🙂"), Text::Plain("a"), Text::Emoji(8, "")]);
    assert_eq!(
        runs(&input).unwrap().values,
        [emoji("🙂", "7"), emoji("🙂", "7"), Value::Record([run("a")].into()), emoji(" ", "8")]
    );
    let input = Text::Parts(vec![Text::Plain("a"), Text::Emoji(7, "🙂"), Text::Plain("b")]);
    let plain_run = |text| Value::Record([run(text)].into());
    assert_eq!(runs(&input).unwrap().values, [plain_run("a"), emoji("🙂", "7"), plain_run("b")]);
    let input = Text::Parts(vec![Text::Plain("a"), bold("b")]);
    assert_eq!(plain(&Value::List(runs(&input).unwrap().values)), "ab");
}

#[test]
fn text_blocks_carry_their_style_neighbours_and_level() {
    let input = [
        Block::Text(Paragraph::Title, Text::Plain("Title")),
        Block::Text(Paragraph::Subtitle, Text::Plain("Subtitle")),
        Block::Text(Paragraph::Kicker, Text::Plain("Kicker")),
        Block::Text(Paragraph::Header, Text::Plain("Header")),
        Block::Text(Paragraph::Subheader, Text::Plain("Subheader")),
        Block::Text(Paragraph::Heading(4), Text::Plain("Heading")),
        paragraph("Paragraph"),
        Block::Divider,
        Block::Text(Paragraph::Footer, Text::Plain("Footer")),
    ];
    let page = document(&input).unwrap();
    let rows = blocks(&page);
    assert_eq!(
        column(rows, "id"),
        (0..9).map(|i| Some(Value::String(format!("block_{i}").into()))).collect::<Vec<_>>()
    );
    assert_eq!(
        column(rows, "style"),
        [
            word("title"),
            word("subtitle"),
            word("kicker"),
            word("header"),
            word("subheader"),
            word("heading"),
            word("paragraph"),
            NONE,
            word("footer"),
        ]
    );
    assert_eq!(
        column(rows, "upper"),
        [
            word(""),
            word("title"),
            word("subtitle"),
            word("kicker"),
            word("header"),
            word("subheader"),
            word("heading"),
            word("paragraph"),
            word("divider"),
        ]
    );
    assert_eq!(column(rows, "index"), (0..9).map(number).collect::<Vec<_>>());
    assert!(rows.iter().all(|row| {
        get(row, "count") == &Value::Int(9)
            && get(row, "path") == &Value::List(vec![])
            && get(row, "cover") == &Value::Bool(false)
    }));
    assert_eq!(get(&rows[5], "level"), &Value::Int(4));
    assert_eq!(plain(get(&rows[6], "runs")), "Paragraph");
    assert_eq!(get(&page, "partial"), &Value::Bool(false));
}

#[test]
fn lists_quotes_posts_and_related_articles_keep_their_fields() {
    let text_runs = |s: &'static str| Value::List(vec![Value::Record([("text", Value::String(s.into()))].into())]);
    let articles = || {
        vec![
            Article {
                photo: Some(1),
                title: "A",
                description: "About",
                author: Some("Writer"),
                date: Some(9),
                url: "https://example.com/a",
                webpage_id: "4:6",
            },
            Article { photo: None, title: "", description: "", author: None, date: None, url: "", webpage_id: "0:0" },
        ]
    };
    for ordered in [true, false] {
        let input = [
            Block::Anchor("top"),
            Block::Author(Text::Plain("Author"), 77),
            Block::List {
                items: vec![
                    item("1.", Some(ordered), line("one")),
                    item(
                        "7.",
                        Some(!ordered),
                        ItemBody::Blocks(vec![
                            Block::Text(Paragraph::Body, anchored("two", Text::Plain("two"))),
                            Block::Divider,
                        ]),
                    ),
                    item("", None, ItemBody::Text(Text::Emoji(7, "🙂"))),
                ],
                ordered,
            },
            Block::Quote { children: vec![paragraph("quote")], caption: Text::Plain("by"), collapsed: ordered },
            Block::PullQuote(Text::Plain("pull"), Text::Plain("who")),
            Block::Details {
                title: Text::Plain("title"),
                children: vec![Block::List {
                    items: vec![item(
                        "",
                        None,
                        ItemBody::Blocks(vec![Block::Text(Paragraph::Body, anchored("mark", Text::Empty))]),
                    )],
                    ordered: true,
                }],
                expanded: ordered,
            },
            Block::Post {
                avatar: Some(0),
                author: "Poster",
                date: 5,
                children: vec![Block::Divider],
                caption: Caption { text: Text::Plain("text"), credit: Text::Plain("credit") },
            },
            Block::Related(Text::Plain("More"), articles()),
        ];
        let page = document(&input).unwrap();
        let expected: Vec<(&str, Vec<(&str, Value<'_>)>)> = vec![
            ("anchor", vec![]),
            ("authorDate", vec![("runs", text_runs("Author")), ("date", Value::Int(77))]),
            (
                "item",
                vec![("runs", text_runs("one")), ("checked", Value::Bool(ordered)), ("ordered", Value::Bool(ordered))],
            ),
            ("item", vec![("runs", text_runs("two")), ("checked", Value::Bool(!ordered))]),
            ("divider", vec![]),
            (
                "item",
                vec![
                    (
                        "runs",
                        Value::List(vec![Value::Record(
                            [("text", Value::String("🙂".into())), ("emoji", Value::String("7".into()))].into(),
                        )]),
                    ),
                    ("checked", Value::Null),
                ],
            ),
            (
                "quote",
                vec![
                    ("parts", Value::List(vec![text_runs("quote")])),
                    ("caption", text_runs("by")),
                    ("collapsed", Value::Bool(ordered)),
                ],
            ),
            ("pullQuote", vec![("runs", text_runs("pull")), ("caption", text_runs("who"))]),
            ("details", vec![("runs", text_runs("title")), ("expanded", Value::Bool(ordered))]),
            ("item", vec![("checked", Value::Null), ("ordered", Value::Bool(true))]),
            ("post", vec![("author", Value::String("Poster".into())), ("date", Value::Int(5))]),
            ("divider", vec![]),
            ("text", vec![("runs", text_runs("text"))]),
            ("text", vec![("runs", text_runs("credit"))]),
            ("relatedHeader", vec![("runs", text_runs("More"))]),
            (
                "relatedArticle",
                vec![
                    ("url", Value::String("https://example.com/a".into())),
                    ("webpageId", Value::String("4:6".into())),
                    ("title", Value::String("A".into())),
                    ("description", Value::String("About".into())),
                    ("author", Value::String("Writer".into())),
                    ("date", Value::Int(9)),
                ],
            ),
            (
                "relatedArticle",
                vec![
                    ("url", Value::String("".into())),
                    ("title", Value::String("".into())),
                    ("description", Value::String("".into())),
                    ("author", Value::Null),
                    ("date", Value::Null),
                    ("tile", Value::Null),
                ],
            ),
        ];
        assert_eq!(kinds(&page), expected.iter().map(|(kind, _)| *kind).collect::<Vec<_>>());
        for (row, (kind, fields)) in blocks(&page).iter().zip(expected) {
            for (key, value) in fields {
                assert_eq!(get(row, key), &value, "{kind} {key}");
            }
        }
        let first_list = if ordered {
            Value::List(vec![Value::String("1.".into()), Value::String("7.".into()), Value::Null])
        } else {
            Value::List(vec![])
        };
        assert_eq!(list(get(&page, "lists")), [first_list, Value::List(vec![Value::Null])]);
        let anchors =
            [anchor("top", "block_0", true), anchor("two", "block_3", false), anchor("mark", "block_9", true)];
        assert_eq!(get(&page, "anchors"), &Value::Record(anchors.into()));
        assert_eq!(
            list(get(&page, "drawn")),
            [
                Value::List(vec![Value::String("avatar_0".into()), Value::Int(0)]),
                Value::List(vec![Value::String("cover_1".into()), Value::Int(1)]),
            ]
        );
        assert_eq!(get(&page, "partial"), &Value::Bool(false));
    }
}

#[test]
fn unknown_blocks_mark_the_page_as_partial() {
    let input = [paragraph("before"), Block::Unsupported, paragraph("after")];
    let page = document(&input).unwrap();
    assert_eq!(kinds(&page), ["text", "text"]);
    assert_eq!(get(&blocks(&page)[1], "upper"), &Value::String("paragraph".into()));
    assert_eq!(get(&blocks(&page)[1], "index"), &Value::Int(2));
    assert_eq!(get(&page, "partial"), &Value::Bool(true));
    let input =
        [Block::List { items: vec![item("", None, ItemBody::Unknown), item("", None, line("known"))], ordered: false }];
    assert_eq!(get(&document(&input).unwrap(), "partial"), &Value::Bool(true));
}

#[test]
fn images_open_the_gallery_and_missing_ones_leave_the_page_partial() {
    let photo = Block::Image {
        drawing: 0,
        picture: 0,
        size: (1280, 720),
        url: Some("https://example.com/photo"),
        webpage_id: "3:9",
        caption: Caption { text: Text::Plain("caption"), credit: Text::Plain("credit") },
        spoiler: false,
    };
    let input = [Block::Cover(Box::new(photo)), Block::Unsupported, Block::Unsupported, paragraph("after")];
    let page = document(&input).unwrap();
    assert_eq!(kinds(&page), ["media", "text"]);
    let row = &blocks(&page)[0];
    assert_eq!(get(row, "cover"), &Value::Bool(true));
    assert_eq!(get(row, "size"), &Value::List(vec![Value::Double(1280.0), Value::Double(720.0)]));
    assert_eq!(plain(get(row, "caption")), "caption");
    assert_eq!(plain(get(row, "credit")), "credit");
    let tile = get(row, "tile");
    assert_eq!(get(tile, "key"), &Value::String("image_0".into()));
    assert_eq!(get(tile, "kind"), &Value::String("photo".into()));
    assert_eq!(get(tile, "image"), &Value::String("media:image_0".into()));
    assert_eq!(get(tile, "gif"), &Value::Null);
    assert_eq!(get(tile, "index"), &Value::Int(0));
    assert_eq!(get(tile, "url"), &Value::String("https://example.com/photo".into()));
    assert_eq!(get(tile, "webpageId"), &Value::String("3:9".into()));
    assert_eq!(get(&blocks(&page)[1], "upper"), &Value::String("cover".into()));
    assert_eq!(list(get(&page, "drawn")), [Value::List(vec![Value::String("image_0".into()), Value::Int(0)])]);
    assert_eq!(list(get(&page, "gallery")), [Value::Int(0)]);
    assert_eq!(get(&page, "partial"), &Value::Bool(true));
}

#[test]
fn videos_need_a_file_and_a_size() {
    let sized = || Block::Video {
        drawing: 0,
        picture: 0,
        size: Some((640, 360)),
        file: 1,
        autoplay: false,
        caption: Caption::default(),
        spoiler: false,
    };
    let bare =
        || Block::Video { drawing: 1, picture: 1, size: None, file: 2, autoplay: false, caption: Caption::default(), spoiler: false };
    let single_input = [sized(), bare(), Block::Unsupported];
    let single = document(&single_input).unwrap();
    assert_eq!(kinds(&single), ["media"]);
    assert_eq!(get(&blocks(&single)[0], "size"), &Value::List(vec![Value::Double(640.0), Value::Double(360.0)]));
    assert_eq!(list(get(&single, "gallery")), [Value::Int(0)]);
    assert_eq!(get(&single, "partial"), &Value::Bool(true));
    let collage_input = [Block::Collage(vec![sized(), bare(), Block::Unsupported, Block::Divider], Caption::default())];
    let collage = document(&collage_input).unwrap();
    let row = &blocks(&collage)[0];
    assert_eq!(list(get(row, "tiles")).len(), 2);
    assert_eq!(get(row, "total"), &Value::Int(4));
    assert_eq!(list(get(&collage, "gallery")), [Value::Int(0), Value::Int(1)]);
}

#[test]
fn a_slideshow_shows_only_its_images() {
    let picture = |drawing, pic| Block::Image {
        drawing,
        picture: pic,
        size: (1280, 720),
        url: None,
        webpage_id: "",
        caption: Caption::default(),
        spoiler: false,
    };
    let clip =
        Block::Video { drawing: 2, picture: 1, size: None, file: 2, autoplay: true, caption: Caption::default(), spoiler: false };
    let input = [Block::Slideshow(vec![picture(0, 0), clip, picture(1, 2)], Caption::default())];
    let page = document(&input).unwrap();
    assert_eq!(kinds(&page), ["slideshow"]);
    assert_eq!(
        list(get(&blocks(&page)[0], "slides")).iter().map(|slide| get(get(slide, "tile"), "key")).collect::<Vec<_>>(),
        [&Value::String("slide_0".into()), &Value::String("slide_1".into())]
    );
    assert_eq!(list(get(&page, "gallery")), [Value::Int(0), Value::Int(2)]);
    assert_eq!(
        list(get(&page, "drawn")),
        [
            Value::List(vec![Value::String("slide_0".into()), Value::Int(0)]),
            Value::List(vec![Value::String("slide_1".into()), Value::Int(1)]),
        ]
    );
}

#[test]
fn code_asks_for_colors_only_with_a_language() {
    let input = [
        Block::Code { text: Text::Plain("let a = 1"), language: "Swift", tokens: None },
        Block::Code { text: Text::Plain("plain"), language: "", tokens: None },
        Block::Code { text: Text::Empty, language: "swift", tokens: None },
    ];
    let page = document(&input).unwrap();
    let rows = blocks(&page);
    assert_eq!(kinds(&page), ["code", "code", "code"]);
    assert_eq!(column(rows, "language"), [word("Swift"), word(""), word("swift")]);
    assert_eq!(column(rows, "code"), [word("let a = 1"), NONE, NONE]);
    assert_eq!(column(rows, "syntax"), [Some(Value::List(vec![])), NONE, NONE]);
    assert_eq!(
        list(get(&page, "highlights")),
        [Value::List(vec![Value::String("let a = 1".into()), Value::String("Swift".into())])]
    );
}

#[test]
fn every_style_marks_its_run() {
    for (style, key) in [
        (Style::Bold, "bold"),
        (Style::Italic, "italic"),
        (Style::Underline, "underline"),
        (Style::Strike, "strike"),
        (Style::Fixed, "mono"),
        (Style::Marked, "marked"),
        (Style::Spoiler, "spoiler"),
        (Style::Card, "card"),
    ] {
        let output = runs(&Text::Styled(style, Box::new(Text::Plain("a")))).unwrap();
        assert_eq!(
            output.values,
            [Value::Record([("text", Value::String("a".into())), (key, Value::Bool(true))].into())]
        );
    }
    let nested = Text::Styled(Style::Superscript, Box::new(Text::Styled(Style::Subscript, Box::new(Text::Plain("a")))));
    assert_eq!(
        runs(&nested).unwrap().values,
        [Value::Record([("text", Value::String("a".into())), ("script", Value::Int(2))].into())]
    );
    let both = Text::Styled(Style::Bold, Box::new(Text::Styled(Style::Italic, Box::new(Text::Plain("a")))));
    assert_eq!(
        runs(&both).unwrap().values,
        [Value::Record(
            [("text", Value::String("a".into())), ("bold", Value::Bool(true)), ("italic", Value::Bool(true))].into()
        )]
    );
    assert_eq!(runs(&Text::Plain("a")).unwrap().values, [Value::Record([("text", Value::String("a".into()))].into())]);
}

#[test]
fn what_cannot_be_drawn_leaves_its_text_and_a_partial_mark() {
    for (text, expected) in
        [(Text::Button(Box::new(Text::Plain("Open"))), "Open"), (Text::Formula("x^2"), "x^2"), (Text::Image(""), "")]
    {
        let input = [Block::Text(Paragraph::Body, text)];
        let page = document(&input).unwrap();
        assert_eq!(plain(get(&blocks(&page)[0], "runs")), expected);
        assert_eq!(get(&page, "partial"), &Value::Bool(true));
    }
    let plain_input = [paragraph("text")];
    let plain_page = document(&plain_input).unwrap();
    assert_eq!(get(&plain_page, "partial"), &Value::Bool(false));
    let empty_input = [Block::Text(Paragraph::Body, Text::Empty)];
    let empty_page = document(&empty_input).unwrap();
    assert_eq!(get(&blocks(&empty_page)[0], "runs"), &Value::List(vec![]));
}
