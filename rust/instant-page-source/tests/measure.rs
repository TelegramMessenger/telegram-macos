use telegram_instant_page_source::measure::{Column, place};
use telegram_instant_page_source::{Block, Item, ItemBody, Link, Paragraph, Style, Text};

#[test]
fn fitted_and_scrolling_formula_keep_the_same_inset() {
    assert_eq!(place(&[14., 320., 10., 300.]).unwrap(), [10., 300., 0., 300.]);
    assert_eq!(place(&[14., 320., 10., 301.]).unwrap(), [0., 320., 10., 321.]);
}

#[test]
fn disclosure_title_aligns_to_ink_and_rounds_down_at_device_scale() {
    assert_eq!(place(&[15., 320., 10., 2., 1., 90., 18.5, 80.]).unwrap(), [197., 8.5, 36., 116.]);
    assert_eq!(place(&[15., 320., 10., 1., 0., 90., 41., 0.]).unwrap(), [33., 7., 56., 56.]);
    assert!(place(&[15., 320., 10., 0., 1., 90., 41., 0.]).is_none());
}

#[test]
fn collage_uses_bleed_and_limits_the_column_count_to_the_media() {
    assert_eq!(place(&[16., 450., 10., 4., 2.]).unwrap(), [6., 438., 2., 218.]);
    assert_eq!(place(&[16., 320., 0., 0., 3.]).unwrap(), [0., 320., 2., 159.]);
}

#[test]
fn table_scroller_uses_strict_pixel_threshold_but_never_extends_content() {
    assert_eq!(place(&[17., 300., 10., 320.5, 26., -1., 0.5, 20.]).unwrap(), [320., 0., 26., 26.]);
    assert_eq!(place(&[17., 300., 10., 321., 26., 15.5, 0.5, 20.]).unwrap(), [320., 22., 48., 68.]);
}

fn column() -> Column {
    Column { width: 321.0, inset: 10.0, scale: 2.0, pixel: 0.5, rtl: false, compact: true, expanded: false }
}

#[test]
fn heading_uses_the_body_column_but_keeps_its_level() {
    let body = column().request(&Block::Text(Paragraph::Body, Text::Plain("Body"))).unwrap();
    let heading = column().request(&Block::Text(Paragraph::Heading(3), Text::Plain("Title"))).unwrap();
    assert_eq!(&body[..4], &[4.0, 10.0, 301.0, 0.0]);
    assert_eq!(&heading[..4], &[6.0, 10.0, 301.0, 3.0]);
    assert_eq!(&column().request(&Block::Divider).unwrap()[..4], &[7.0, 80.0, 160.0, 0.5]);
}

#[test]
fn code_reserves_only_a_nonempty_header_and_subtracts_real_font_overheads() {
    for (language, header) in [(" \n", 0.0), ("swift", 22.0)] {
        let block = Block::Code { text: Text::Plain("return"), language, tokens: None };
        let request = column().request(&block).unwrap();
        assert_eq!(&request[..5], &[8.0, 10.0, 283.0, header, 9.0]);
        assert_eq!(place(&[8.0, 2.5, 9.0, 15.0, header]).unwrap(), [3.5, 0.0, header + 3.5, header + 18.5]);
    }
}

#[test]
fn list_resolves_explicit_numbers_and_task_state_before_measuring_labels() {
    let item = |number, checked, text| Item { number, checked, body: ItemBody::Text(Text::Plain(text)) };
    let block = Block::List {
        ordered: true,
        items: vec![
            item("12", None, "123"),
            item("\u{1f}tg-md-task:checked", Some(false), "שלום"),
            item("", None, "a"),
        ],
    };
    let plan = column().request(&block).unwrap();
    assert_eq!(&plan[3..5], &[1.0, 4.0]);
    assert_eq!(&plan[8..], &[-1.0, 0.0, 0.0, -1.0, -1.0, -1.0]);
    let column = place(&[11.0, 10.0, 301.0, 31.0, 13.2, 1.0]).unwrap();
    assert_eq!(column, [10.0, 262.0, 31.0, 22.0]);
    let marker = |task, number| place(&[12.0, 321.0, 10.0, 1.0, 31.0, 22.0, task, number, 4.0, 16.0, 15.0]).unwrap();
    assert_eq!(marker(0.0, 15.0), [293.0, 7.0, 18.0, 18.0]);
    assert_eq!(marker(-1.0, 15.0), [280.0, 6.0, 15.0, 20.0]);
    assert_eq!(marker(-1.0, -1.0), [285.0, 13.0, 4.0, 4.0]);
}

#[test]
fn collapsed_quote_requests_three_lines_then_its_children_in_the_same_column() {
    let block = Block::Quote {
        children: vec![Block::Text(Paragraph::Body, Text::Plain("a ب")), Block::Divider],
        caption: Text::Empty,
        collapsed: true,
    };
    let mut col = column();
    assert_eq!(&col.request(&block).unwrap()[..5], &[10.0, 36.0, 266.0, 3.0, 1.0]);
    col.expanded = true;
    assert_eq!(&col.request(&block).unwrap()[..5], &[10.0, 36.0, 266.0, -1.0, 1.0]);
    assert_eq!(place(&[10.0, 10.0, 2.0, 1.0]).unwrap()[0], 24.0);
}

#[test]
fn formatted_right_to_left_text_moves_the_quote_mark_to_the_right() {
    for text in [
        Text::Styled(Style::Bold, Box::new(Text::Plain("שלום"))),
        Text::Link(
            Link { target: "https://t.me", webpage_id: "", misnamed: false, contact: false, partial: false },
            Box::new(Text::Plain("مرحبا")),
        ),
        Text::Parts(vec![Text::Plain("1. "), Text::Styled(Style::Italic, Box::new(Text::Plain("שלום")))]),
    ] {
        let block =
            Block::Quote { children: vec![Block::Text(Paragraph::Body, text)], caption: Text::Empty, collapsed: false };
        assert_eq!(&column().request(&block).unwrap()[..5], &[10.0, 26.0, 276.0, 0.0, 1.0]);
    }
}

#[test]
fn a_quote_of_a_list_or_of_a_quote_has_its_mark_on_their_side() {
    let quote = |child| Block::Quote { children: vec![child], caption: Text::Empty, collapsed: false };
    let list = |word| Block::List {
        ordered: false,
        items: vec![Item { number: "", checked: None, body: ItemBody::Text(Text::Plain(word)) }],
    };
    let text = |word| Block::Text(Paragraph::Body, Text::Plain(word));
    for (child, side) in [
        (list("שלום"), [26.0, 1.0]),
        (quote(text("שלום")), [26.0, 1.0]),
        (quote(list("שלום")), [26.0, 1.0]),
        (list("one"), [19.0, 0.0]),
        (quote(text("one")), [19.0, 0.0]),
    ] {
        let plan = column().request(&quote(child)).unwrap();
        assert_eq!([plan[1], plan[4]], side);
    }
}

#[test]
fn pull_quote_refits_after_shaping_then_places_the_caption_outside_the_mark() {
    let plan = column().request(&Block::PullQuote(Text::Plain("a"), Text::Plain("b"))).unwrap();
    assert_eq!(&plan[..7], &[9.0, 36.0, 249.0, 26.0, 301.0, 10.5, 2.5]);
    assert_eq!(place(&[9.0, 22.5, 249.0, 26.0, 301.0]).unwrap()[..2], [74.5, 22.5]);
    assert_eq!(place(&[13.0, 10.5, 2.0, 3.0, 15.0, 16.0, 2.5, 4.0]).unwrap(), [8.5, 31.0, 26.0, 48.5]);
}

#[test]
fn nested_markers_survive_exhaustion_of_the_text_column() {
    let mut col = column();
    col.inset = 0.0;
    let block = Block::List {
        ordered: false,
        items: vec![Item { number: "", checked: None, body: ItemBody::Text(Text::Plain("פריט")) }],
    };
    for _ in 0..16 {
        let plan = col.request(&block).unwrap();
        assert_eq!(&plan[8..], &[-1.0, -2.0]);
        col.width = place(&[11.0, 0.0, plan[2], 0.0, 12.0, plan[3]]).unwrap()[1];
    }
    assert_eq!(col.width, -159.0);
}

#[test]
fn refuses_incomplete_metrics_and_invalid_scale() {
    assert!(place(&[8.0, 0.0, 1.0, 2.0]).is_none());
    assert!(place(&[9.0, f64::NAN, 1.0, 2.0, 3.0]).is_none());
    assert!(Column { scale: 0.0, ..column() }.request(&Block::Divider).is_none());
}
