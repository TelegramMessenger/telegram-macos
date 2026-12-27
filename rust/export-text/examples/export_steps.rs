#![forbid(unsafe_code)]

use std::io::{BufRead, Write};
use telegram_export_text::{EarlierPage, ExportSelection, ExportState, ExportUpdate, MessageOrder};

fn number(word: &str) -> Option<i64> {
    (word != "-").then(|| word.parse().unwrap())
}

fn message(word: &str) -> MessageOrder {
    let mut parts = word.split(':').map(|part| part.parse::<i64>().unwrap());
    let mut next = || parts.next().unwrap();
    MessageOrder { timestamp: next() as i32, namespace: next() as i32, id: next() as i32, peer: next() }
}

fn shown(message: Option<MessageOrder>) -> String {
    message.map_or("-".into(), |m| format!("{}:{}:{}:{}", m.timestamp, m.namespace, m.id, m.peer))
}

fn state(words: &[&str]) -> String {
    let mut state = ExportState::new(words[0] == "1");
    let mut out = String::new();
    for &word in &words[1..] {
        let effects = match word {
            "x" => state.cancel(),
            "p" => state.apply(ExportUpdate::Progress),
            "e" => state.apply(ExportUpdate::Encrypting),
            "f" => state.apply(ExportUpdate::Failed),
            _ => state.apply(ExportUpdate::Completed {
                has_failed_chats: word.as_bytes()[1] == b'1',
                encrypted: word.as_bytes()[2] == b'1',
            }),
        };
        let effects: Vec<_> = effects.iter().map(|effect| format!("{effect:?}")).collect();
        out.push_str(&format!("{}/{};", effects.join(","), u8::from(state.is_finished())));
    }
    out
}

fn step(words: &[&str]) -> String {
    let selection = ExportSelection {
        from: number(words[0]).map(|n| n as i32),
        until: number(words[1]).map(|n| n as i32),
        lower_bound: (words[2] != "-").then(|| message(words[2])),
        limit: number(words[3]),
    };
    let exported = words[6].parse().unwrap();
    format!("{:?} {}", selection.step(message(words[4]), words[5] == "1", exported), selection.covers_whole_chat())
}

fn newest(words: &[&str]) -> String {
    let count = words[0].parse().unwrap();
    let from = number(words[1]).map(|n| n as i32);
    let until = number(words[2]).map(|n| n as i32);
    let mut pages = words[3..].iter();
    let mut edges = Vec::new();
    let found = ExportSelection::newest(count, from, until, |edge| {
        edges.push(shown(edge));
        let page = pages.next()?;
        let (more, candidates) = page.split_at(1);
        let candidates = candidates.split(',').filter(|c| !c.is_empty()).map(|c| {
            let (message_word, exportable) = c.split_once('+').unwrap();
            (message(message_word), exportable == "1")
        });
        Some(EarlierPage { candidates: candidates.collect(), has_more_earlier: more == "1" })
    });
    let found = found.map_or("nil".into(), |s| format!("{} {:?}", shown(s.lower_bound), s.limit));
    format!("{found} {}", edges.join(","))
}

pub fn answer(line: &str) -> String {
    let words: Vec<_> = line.split(' ').collect();
    match words[0] {
        "S" => state(&words[1..]),
        "T" => step(&words[1..]),
        _ => newest(&words[1..]),
    }
}

fn main() {
    let mut out = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines() {
        writeln!(out, "{}", answer(&line.unwrap())).unwrap();
    }
}
