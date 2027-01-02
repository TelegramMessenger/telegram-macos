use telegram_instant_page_source::{Block, Item, ItemBody, Paragraph, Style, Text, TooDeep, Value, document};

fn field<'a>(value: &'a Value<'_>, key: &str) -> &'a Value<'a> {
    let Value::Record(fields) = value else { panic!() };
    &fields.0.iter().find(|(name, _)| *name == key).unwrap().1
}

fn array<'a>(value: &'a Value<'_>) -> &'a [Value<'a>] {
    let Value::List(items) = value else { panic!() };
    items
}

fn item(body: ItemBody<'_>) -> Item<'_> {
    Item { body, number: "", checked: None }
}

fn paragraph(text: &str) -> Block<'_> {
    Block::Text(Paragraph::Body, Text::Plain(text))
}

fn check(items: Vec<Item<'_>>, ordered: bool, rtl: bool) {
    let blocks = [Block::List { items, ordered }];
    let doc = document(&blocks).unwrap();
    let rows = array(field(&doc, "blocks"));
    assert!(!rows.is_empty());
    for row in rows {
        if field(row, "kind") == &Value::String("item".into()) {
            assert_eq!(field(row, "listRTL"), &Value::Bool(rtl));
        }
    }
}

#[test]
fn first_letter_sets_the_side_for_every_marker_and_body() {
    for (texts, rtl) in [
        (["שלום עולם", "פריט שני"], true),
        (["English note،", "Say שלום"], false),
        (["1. שלום", "פריט"], true),
        (["One", "Two"], false),
        (["12،!", "٠١ 𞤀"], true),
        (["123", "..."], false),
        (["短条目", "שלום"], false),
    ] {
        for ordered in [false, true] {
            check(texts.map(|s| item(ItemBody::Text(Text::Plain(s)))).into(), ordered, rtl);
            check(texts.map(|s| item(ItemBody::Blocks(vec![paragraph(s)]))).into(), ordered, rtl);
        }
    }
}

#[test]
fn nested_items_inherit_the_outer_direction_without_affecting_siblings() {
    let list = |s| Block::List { ordered: false, items: vec![item(ItemBody::Text(Text::Plain(s)))] };
    let outer = item(ItemBody::Blocks(vec![paragraph("1"), list("שלום"), list("One")]));
    check(vec![outer], false, true);
    check(vec![item(ItemBody::Text(Text::Plain("One")))], false, false);
}

#[test]
fn quote_text_precedes_its_caption_and_details_title_precedes_children() {
    let quote = Block::Quote { children: vec![paragraph("א")], caption: Text::Plain("English"), collapsed: true };
    check(vec![item(ItemBody::Blocks(vec![quote]))], true, true);
    let title = Text::Styled(Style::Bold, Box::new(Text::Plain("Section")));
    let section = Block::Details { title, children: vec![paragraph("שלום")], expanded: true };
    check(vec![item(ItemBody::Blocks(vec![section]))], false, false);
}

#[test]
fn direction_cannot_bypass_the_text_depth_limit() {
    let text = (0..500).fold(Text::Plain("שלום"), |t, _| Text::Styled(Style::Bold, Box::new(t)));
    let list = Block::List { ordered: false, items: vec![item(ItemBody::Text(text))] };
    assert_eq!(document(&[list]), Err(TooDeep));
}

#[test]
fn legacy_tasks_leave_blank_numbers_and_explicit_state_wins() {
    let checked = "\u{1f}tg-md-task:checked";
    let items = vec![
        Item { number: "17", ..item(ItemBody::Text(Text::Plain("First"))) },
        item(ItemBody::Text(Text::Plain("Blank number"))),
        Item { number: checked, ..item(ItemBody::Blocks(vec![paragraph("Legacy task")])) },
        Item { number: checked, checked: Some(false), body: ItemBody::Text(Text::Plain("Explicit task")) },
    ];
    let input = [Block::List { items, ordered: true }];
    let page = document(&input).unwrap();
    assert_eq!(array(&array(field(&page, "lists"))[0]), [Value::String("17".into()), Value::Null, Value::Null, Value::Null]);
    let rows = array(field(&page, "blocks"));
    for (i, state) in [Value::Null, Value::Null, Value::Bool(true), Value::Bool(false)].iter().enumerate() {
        assert_eq!(field(&rows[i], "checked"), state);
    }
}

#[test]
fn legacy_unchecked_works_without_numbering_and_near_matches_are_not_tasks() {
    let items = [None, Some(true)].map(|checked| Item {
        number: "\u{1f}tg-md-task:unchecked", checked, body: ItemBody::Text(Text::Plain("task")),
    });
    let input = [Block::List { items: items.into(), ordered: false }, Block::List {
        items: vec![Item { number: "tg-md-task:checked", ..item(ItemBody::Text(Text::Plain("normal"))) }], ordered: true,
    }];
    let page = document(&input).unwrap();
    let rows = array(field(&page, "blocks"));
    assert_eq!(field(&rows[0], "checked"), &Value::Bool(false));
    assert_eq!(field(&rows[1], "checked"), &Value::Bool(true));
    assert_eq!(field(&rows[2], "checked"), &Value::Null);
    assert_eq!(array(&array(field(&page, "lists"))[1]), [Value::String("tg-md-task:checked".into())]);
}
