use std::io::{BufRead, Write};

use telegram_assistant_chats::{Answer, CardState, HistoryEdit, Record, Speaker};

fn main() {
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        writeln!(out, "{}", answer(&line.unwrap())).unwrap();
    }
}

fn number(word: &str) -> Option<i64> {
    word.parse().ok()
}

fn id(word: &str) -> Option<i32> {
    word.parse().ok()
}

fn text(word: &str) -> Option<String> {
    let hex = word.strip_prefix('x')?;
    let byte = |at: usize| u8::from_str_radix(&hex[at..at + 2], 16).unwrap();
    Some(String::from_utf8((0..hex.len()).step_by(2).map(byte).collect()).unwrap())
}

fn hex(text: &str) -> String {
    text.bytes().fold("x".to_owned(), |all, byte| all + &format!("{byte:02x}"))
}

fn records(word: &str) -> Vec<Record> {
    let record = |part: &str| {
        let w: Vec<&str> = part.split(':').collect();
        Record { id: id(w[0]).unwrap(), outgoing: w[1] == "1", has_widget: w[2] == "1", agent: number(w[3]) }
    };
    word.split(',').filter(|part| *part != "-").map(record).collect()
}

fn optional<T: std::fmt::Display>(value: Option<T>) -> String {
    value.map_or_else(|| "-".to_owned(), |value| value.to_string())
}

fn speaker(speaker: Option<Speaker>) -> String {
    speaker.map_or_else(|| "-".to_owned(), |s| format!("{}/{}/{}", s.agent, optional(s.round), u8::from(s.summary)))
}

fn word(edit: &HistoryEdit) -> String {
    use HistoryEdit::*;
    match edit {
        OpenBubble(id, by) => format!("open {id} {}", speaker(*by)),
        Write(words, id) => format!("write {} {id}", hex(words)),
        CloseBubble(id, words) => format!("close {id} {}", hex(words)),
        Answer(words, id, by, to) => {
            format!("answer {} {} {} {}", hex(words), optional(*id), speaker(*by), optional(*to))
        }
        AddCard(id, data, by) => format!("add {id} {} {}", hex(data), speaker(*by)),
        ShowCard(id, data) => format!("show {id} {}", hex(data)),
        UpdateCard(id, data) => format!("update {id} {}", hex(data)),
        MoveCard(id, to) => format!("move {id} {to}"),
        SettleCard(id, state) => {
            let state = match state {
                CardState::Done => "done",
                CardState::Failed => "failed",
                CardState::Stopped => "stopped",
            };
            format!("settle {id} {state}")
        }
        KeepCard(id) => format!("keep {id}"),
        AddStopped(id, start, end, after, by) => {
            format!("stopped {id} {start} {end} {} {}", optional(*after), speaker(*by))
        }
        Announce => "announce".to_owned(),
        Link(id, turn) => format!("link {id} {}", hex(turn)),
        Remove(id) => format!("remove {id}"),
    }
}

pub fn answer(line: &str) -> String {
    let mut steps = line.split(';');
    let w: Vec<&str> = steps.next().unwrap().split(' ').collect();
    let by = number(w[0]).map(|agent| Speaker { agent, round: number(w[1]), summary: w[2] == "1" });
    let mut state = Answer::new(id(w[6]).unwrap(), by, text(w[3]), id(w[4]), text(w[5]).unwrap());
    let mut result = String::new();
    for step in steps {
        let w: Vec<&str> = step.split(' ').collect();
        let next = || id(w[2]).unwrap();
        let edits = match w[0] {
            "begin" => state.begin(&records(w[1]), next(), id(w[3])),
            "join" => state.join(&text(w[3]).unwrap()),
            "queue" => {
                state.queue();
                Vec::new()
            }
            "leave" => {
                result += if state.leave_queue() { "queued " } else { "free " };
                Vec::new()
            }
            "write" => state.write(&text(w[3]).unwrap(), &records(w[1]), next()),
            "show" => state.show(&text(w[3]).unwrap(), next()),
            "drop" => state.drop_card(),
            "finish" => state.finish(&text(w[3]).unwrap(), text(w[4]).as_deref(), next()),
            "stop" => state.stop(text(w[3]).as_deref(), next(), id(w[4]).unwrap(), id(w[5])),
            "fail" => state.fail(text(w[3]).as_deref(), next()),
            "suspend" => state.suspend(next()),
            _ => {
                state.abandon();
                Vec::new()
            }
        };
        let edits: Vec<String> = edits.iter().map(word).collect();
        result += &format!(
            "{}[{} {} {} {} {}]",
            edits.join(","),
            optional(state.asked()),
            optional(state.bubble()),
            optional(state.card()),
            state.turn().map_or_else(|| "-".to_owned(), hex),
            u8::from(state.is_over()),
        );
    }
    result
}
