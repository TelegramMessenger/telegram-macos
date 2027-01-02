#[allow(dead_code)]
#[path = "../examples/instant_pages.rs"]
mod protocol;

#[test]
fn recorded_swift_answers() {
    for (i, line) in include_str!("instant_page.txt").lines().enumerate() {
        let (case, expected) = line.split_once('\t').unwrap();
        assert_eq!(protocol::answer(case), expected, "line {}", i + 1);
    }
}

#[test]
fn a_detected_mail_or_phone_link_in_capitals_keeps_its_own_scheme() {
    use telegram_export_text::{Block, RichText, instant_page_html};
    for target in ["MAILTO:ada@example.com", "Tel:+15550100"] {
        let link = RichText::AutoUrl(Box::new(RichText::Plain(target)));
        let html = instant_page_html(&[Block::Paragraph(link)], true, |_| String::new());
        assert!(html.contains(&format!("href=\"{target}\"")), "{html}");
    }
}

#[test]
fn raised_and_lowered_digits_stay_raised_and_lowered_in_the_text() {
    use telegram_export_text::{Block, ItemBody, ListItem, RichText, TextStyle, instant_page_text, plain_text};
    let scripted = |style, text| RichText::Styled(style, Box::new(RichText::Plain(text)));
    let shown = |text: RichText| instant_page_text(&[Block::Paragraph(text)]);
    let power = || RichText::Concat(vec![RichText::Plain("10"), scripted(TextStyle::Superscript, "6")]);
    assert_eq!(shown(power()), "10⁶");
    let water = RichText::Concat(vec![RichText::Plain("H"), scripted(TextStyle::Subscript, "2"), RichText::Plain("O")]);
    assert_eq!(shown(water), "H₂O");
    assert_eq!(shown(scripted(TextStyle::Superscript, "(n+1)")), "⁽ⁿ⁺¹⁾");
    assert_eq!(shown(scripted(TextStyle::Subscript, "x1")), "x1");
    assert_eq!(shown(scripted(TextStyle::Superscript, "TM")), "TM");
    let item = ListItem { body: ItemBody::Text(power()), number: None, checked: None };
    assert_eq!(instant_page_text(&[Block::List { items: vec![item], is_ordered: false }]), "- 10⁶");
    assert_eq!(plain_text(&power()), "10⁶");
}

#[test]
fn formatting_helpers_preserve_edge_cases() {
    use telegram_export_text::{
        Block, Cell, ItemBody, ListItem, RichText, TextStyle, instant_page_html, instant_page_text,
    };
    let blocks = vec![
        Block::Heading(RichText::Plain("low"), 0),
        Block::Heading(RichText::Plain("high"), 9),
        Block::Paragraph(RichText::Plain("a\n\u{0301}b\nc")),
        Block::Paragraph(RichText::AutoUrl(Box::new(RichText::Plain("a://\u{0301}://b")))),
        Block::Paragraph(RichText::AutoUrl(Box::new(RichText::Plain("mailto\u{0301}:a@b")))),
        Block::Paragraph(RichText::AutoEmail(Box::new(RichText::Plain("a&b@c.org")))),
        Block::Paragraph(RichText::AutoPhone(Box::new(RichText::Plain("+1\"2")))),
        Block::Paragraph(RichText::AutoUrl(Box::new(RichText::Styled(
            TextStyle::Superscript,
            Box::new(RichText::Plain("example.com/10")),
        )))),
        Block::List {
            items: vec![
                ListItem { body: ItemBody::Text(RichText::Plain("min")), number: Some("-2147483648"), checked: Some(true) },
                ListItem { body: ItemBody::Text(RichText::Plain("max")), number: Some("2147483647"), checked: Some(false) },
                ListItem { body: ItemBody::Text(RichText::Plain("auto")), number: None, checked: None },
            ],
            is_ordered: true,
        },
        Block::Table {
            title: RichText::Empty,
            rows: vec![vec![
                Cell { text: Some(RichText::Plain("x\ny")), is_header: true, colspan: 2, rowspan: 3 },
                Cell { text: None, is_header: false, colspan: 1, rowspan: 1 },
            ]],
        },
    ];
    let html = instant_page_html(&blocks, false, |_| String::new());
    assert!(html.contains("<h1>low</h1>\n"));
    assert!(html.contains("<h6>high</h6>\n"));
    assert!(html.contains("<p>a\n\u{0301}b<br>c</p>\n"));
    assert!(html.contains("<a href=\"http://a://\u{0301}://b\">"));
    assert!(html.contains("<a href=\"http://mailto\u{0301}:a@b\">"));
    assert!(html.contains("<a href=\"mailto:a&amp;b@c.org\">a&amp;b@c.org</a>"));
    assert!(html.contains("<a href=\"tel:+1&quot;2\">+1\"2</a>"));
    assert!(html.contains("<li value=\"-2147483648\">&#9745; min</li>\n"));
    assert!(html.contains("<li value=\"2147483647\">&#9744; max</li>\n"));
    assert!(html.contains("<li>auto</li>\n"));
    assert!(html.contains("<th colspan=\"2\" rowspan=\"3\">x<br>y</th>\n"));
    assert!(html.contains("<td></td>\n"));
    assert!(html.ends_with("<p class=\"details\">The app has only the beginning of this message.</p>\n"));
    let text = instant_page_text(&blocks);
    assert!(text.contains("-2147483648. ☑ min\n"));
    assert!(text.contains("2147483647. ☐ max\n"));
    assert!(text.contains("3. auto\n"));
    assert!(text.contains("x y\t"));
}
