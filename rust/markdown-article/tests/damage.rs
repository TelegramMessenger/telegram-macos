#[allow(dead_code)]
mod corpus;

use corpus::message::*;
use telegram_markdown_article::{Message, article};

fn message() -> Vec<u8> {
    let mut draft = Draft::default();
    let item = [part(4, PARAGRAPH), Part { value: 7, ..part(3, ITEM) }, part(2, NUMBERS)];
    let table = Part { columns: &[0, 2], ..part(5, TABLE) };
    let link = Look { link: Some("https://example.org"), title: Some("title"), ..Look::default() };
    draft.run("Заголовок", Look::default(), &[Part { value: 1, ..part(1, HEADING) }]);
    draft.run("[ ] 😀", link, &item);
    draft.run("<br>", Look { style: HTML, ..Look::default() }, &item);
    draft.run("TGMDMATH1TGMD", Look { style: STRONG, ..Look::default() }, &item);
    draft.run("[x]", Look::default(), &[part(8, CELL), part(6, ROW), table]);
    draft.run("a\r\n", Look::default(), &[Part { hint: Some("Swift"), ..part(9, CODE) }]);
    draft.formula("TGMDMATH1TGMD", "x", true, Some((1, 2, [1.0, 2.0, 20.0, 1.0, 1.0])));
    draft.message()
}

fn is_accepted(message: &[u8]) -> bool {
    let Some(message) = Message::read(message) else { return false };
    article(&message, |link| Some(link.into())).is_some_and(|article| !article.write(&message).is_empty())
}

#[test]
fn a_message_that_is_cut_or_longer_is_refused() {
    let mut message = message();
    assert!(is_accepted(&message));
    assert!((0..message.len()).all(|end| !is_accepted(&message[..end])));
    message.push(0);
    assert!(!is_accepted(&message));
}

#[test]
fn every_byte_may_have_every_value() {
    let mut message = message();
    let mut refused = 0;
    for at in 0..message.len() {
        let byte = message[at];
        for value in 0..=u8::MAX {
            message[at] = value;
            refused += usize::from(!is_accepted(&message));
        }
        message[at] = byte;
    }
    assert!(refused > message.len() * 100, "{refused}");
}

#[test]
fn runs_that_do_not_cover_the_text_are_refused() {
    let shows = |text: &str, runs: &[(u32, u32)]| {
        let mut draft = Draft::default();
        draft.text += text;
        runs.iter().for_each(|&(at, length)| draft.raw_run(at, length, Look::default(), &[part(1, PARAGRAPH)]));
        is_accepted(&draft.message())
    };
    assert!(shows("ab", &[(0, 1), (1, 1)]));
    let refused: [&[_]; 8] = [
        &[(0, 1)],
        &[(0, 3)],
        &[(1, 1)],
        &[(0, 2), (1, 1)],
        &[(0, u32::MAX)],
        &[(0, u32::MAX), (0, 2)],
        &[(0, 0), (0, 2)],
        &[(0, 2), (2, 1)],
    ];
    assert!(refused.iter().all(|runs| !shows("ab", runs)));
    assert!(shows("\u{1F986}", &[(0, 2)]) && !shows("\u{1F986}", &[(0, 1), (1, 1)]));
}

#[test]
fn a_part_keeps_its_place_and_its_kind() {
    let shows = |first: &[Part], second: &[Part]| {
        let mut draft = Draft::default();
        draft.run("a", Look::default(), first);
        draft.run("b", Look::default(), second);
        is_accepted(&draft.message())
    };
    let (text, quote) = (part(1, PARAGRAPH), part(2, QUOTE));
    assert!(shows(&[text, quote], &[text, quote]));
    assert!(!shows(&[text, quote], &[text]));
    assert!(!shows(&[text], &[part(1, CODE)]));
    assert!(!shows(&[text], &[Part { value: 1, ..text }]));
    assert!(!shows(&[part(0, PARAGRAPH)], &[part(0, PARAGRAPH)]));
    assert!(!shows(&[part(1, 12)], &[part(1, 12)]));
    let code = |hint| [Part { hint: Some(hint), ..part(1, CODE) }];
    assert!(shows(&code("é"), &code("e\u{301}")) && !shows(&code("é"), &code("e")));
}
