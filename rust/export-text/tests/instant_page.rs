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
