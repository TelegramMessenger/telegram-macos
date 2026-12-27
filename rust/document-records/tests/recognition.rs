#![forbid(unsafe_code)]

use std::fmt::Write;
use telegram_document_records::recognition::{Page, Word, read};

#[test]
fn windows_text_reader_page_and_reading() {
    compare(include_str!("recognition.txt"));
}

fn compare(data: &str) {
    for case in data.lines() {
        let (input, expected) = case.split_once('\t').unwrap();
        let mut languages = Vec::new();
        let mut pages = Vec::new();
        for entry in input.split('|') {
            let mut fields = entry.split(':');
            languages.push(fields.next().unwrap());
            let angle = fields.next().unwrap().parse().unwrap();
            let text = fields.next().unwrap();
            let mut lines = Vec::new();
            for line in text.split('/').filter(|s| !s.is_empty() && *s != "?") {
                let mut words = Vec::new();
                for word in line.split_whitespace() {
                    let mut parts = word.split(',');
                    let text = match parts.next().unwrap() {
                        "-" => "",
                        text => text,
                    };
                    let frame = std::array::from_fn(|_| parts.next().unwrap().parse().unwrap());
                    words.push(Word { text, frame });
                }
                lines.push(words);
            }
            pages.push((angle, text != "?", lines));
        }
        let lines: Vec<Vec<_>> = pages.iter().map(|(_, _, rows)| rows.iter().map(Vec::as_slice).collect()).collect();
        let mut calls = Vec::new();
        let result = read([100, 50], &languages, |i| {
            calls.push(languages[i]);
            Ok::<_, ()>(pages[i].1.then_some(Page { lines: &lines[i], angle: pages[i].0 }))
        })
        .unwrap();
        let mut answer = calls.join(",");
        answer.push(':');
        if let Some(result) = result {
            for (i, line) in result.lines.iter().enumerate() {
                if i > 0 {
                    answer.push('/');
                }
                write!(answer, "{}:", line.text).unwrap();
                for (j, value) in line.corners.into_iter().flatten().chain(line.bounds).enumerate() {
                    if j > 0 {
                        answer.push(',');
                    }
                    write!(answer, "{:x}", value.to_bits()).unwrap();
                }
            }
        } else {
            answer.push('?');
        }
        assert_eq!(answer, expected, "{input}");
    }
}

#[test]
fn limits_and_cancelled_requests() {
    let long = "𐀀".repeat(513);
    let words = [Word { text: &long, frame: [0.; 4] }];
    let lines = [words.as_slice()];
    let page = |_| Ok::<_, ()>(Some(Page { lines: &lines, angle: 0. }));
    assert_eq!(read([1, 1], &["en"], page), Ok(None));
    assert_eq!(read([1, 0], &["en"], page), Ok(None));
    assert_eq!(read([1, 1], &["ru", "en"], Err), Err(0));
    let calls = [vec![], vec![Word { text: "Привет", frame: [0.; 4] }]];
    let views = calls.each_ref().map(Vec::as_slice);
    let chosen = read([1, 1], &["en", "ru"], |i| {
        assert_eq!(i, 1);
        Ok::<_, ()>(Some(Page { lines: &views, angle: 0. }))
    })
    .unwrap()
    .unwrap();
    assert_eq!(chosen.language, Some(1));
}

#[test]
fn combining_mark_after_hyphen_is_not_a_language_separator() {
    let mut calls = Vec::new();
    let result = read([100, 50], &["en", "ru-\u{301}RU"], |i| {
        calls.push(i);
        Ok::<_, ()>(Some(Page { lines: &[], angle: 0. }))
    })
    .unwrap()
    .unwrap();
    assert_eq!(calls, [0]);
    assert_eq!(result.language, Some(0));
}
