use std::fmt::Write;
use telegram_caption_wire::{
    Call, Event, Operation, Reply, Request, Word, decode_events, decode_samples, encode_events, encode_samples,
};

fn bytes(word: &str) -> Vec<u8> {
    word.as_bytes()[1..]
        .chunks(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).expect("hex"), 16).expect("a byte"))
        .collect()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn words(out: &mut String, list: &[Word]) {
    write!(out, " {}", list.len()).expect("written");
    for word in list {
        let (start, end) = (word.start.to_bits(), word.end.to_bits());
        write!(out, " {}:{start:x}:{end:x}:{}", hex(word.text.as_bytes()), word.join).expect("written");
    }
}

fn events(out: &mut String, list: &[Event]) {
    write!(out, " [{}", list.len()).expect("written");
    for event in list {
        match event {
            Event::Commit(list) => {
                out.push_str(" c");
                words(out, list);
            }
            Event::Partial { open, tail } => {
                out.push_str(" p");
                words(out, open);
                words(out, tail);
            }
            Event::Language(code) => write!(out, " l {}", hex(code.as_bytes())).expect("written"),
            Event::EndOfTurn { at, probability } => {
                write!(out, " e {:x} {:x}", at.to_bits(), probability.to_bits()).expect("written");
            }
        }
    }
    out.push(']');
}

fn request(out: &mut String, request: &Request) {
    match request {
        Request::BeginLoad { recognizer_bytes, voice_detector_bytes, threads } => {
            write!(out, "begin {recognizer_bytes} {voice_detector_bytes} {threads}")
        }
        Request::ModelPart { part, offset, bytes } => write!(out, "part {} {offset} {}", *part as u8, hex(bytes)),
        Request::FinishLoad => write!(out, "finishLoad"),
        Request::Open { stream, languages } => write!(out, "open {stream} {}", hex(languages.as_bytes())),
        Request::Append { stream, sequence, samples } => write!(out, "append {stream} {sequence} {}", hex(samples)),
        Request::Finish { stream, sequence } => write!(out, "finish {stream} {sequence}"),
        Request::Close { stream } => write!(out, "close {stream}"),
        Request::Release => write!(out, "release"),
    }
    .expect("written");
}

pub fn answer(line: &str) -> String {
    let mut parts = line.split_ascii_whitespace();
    let kind = parts.next().expect("a kind");
    let mut next = || parts.next().expect("a word");
    let operation = |word: &str| Operation::new(word.parse().expect("a number")).expect("an operation");
    let mut out = String::new();
    match kind {
        "q" => {
            let operation = operation(next());
            let Some(found) = Request::decode(operation, &bytes(next())) else { return "none".into() };
            request(&mut out, &found);
            write!(out, " {}", hex(&found.encode().expect("valid"))).expect("written");
        }
        "c" => {
            let operation = operation(next());
            let Some(call) = Call::decode(operation, &bytes(next())) else { return "none".into() };
            write!(out, "{} ", call.session).expect("written");
            request(&mut out, &call.request);
            write!(out, " {}", hex(&call.encode().expect("valid"))).expect("written");
        }
        "r" => {
            let operation = operation(next());
            let Some(asked) = Request::decode(operation, &bytes(next())) else { return "no request".into() };
            let data = bytes(next());
            let Some(reply) = Reply::decode(&data, &asked) else { return "none".into() };
            match &reply {
                Reply::Accepted => out.push_str("accepted"),
                Reply::Languages(codes) => {
                    out.push_str("languages");
                    codes.iter().for_each(|code| write!(out, " {}.", hex(code.as_bytes())).expect("written"));
                }
                Reply::Transcript { stream, sequence, events: list } => {
                    write!(out, "transcript {stream} {sequence}").expect("written");
                    events(&mut out, list);
                }
                Reply::LoadFailed(reason) => write!(out, "failed {}", hex(reason.as_bytes())).expect("written"),
                Reply::Refused(refusal) => write!(out, "refused {}", *refusal as u8).expect("written"),
            }
            write!(out, " {}", hex(&reply.encode().expect("valid"))).expect("written");
        }
        "e" => {
            let data = bytes(next());
            let Some(list) = decode_events(&data) else { return "none".into() };
            events(&mut out, &list);
            write!(out, " {}", hex(&encode_events(&list).expect("valid"))).expect("written");
        }
        "s" => {
            let reason = String::from_utf8(bytes(next())).expect("text");
            out = hex(&Reply::LoadFailed(reason).encode().expect("bytes"));
        }
        _ => {
            let Some(samples) = decode_samples(&bytes(next())) else { return "none".into() };
            out = hex(&encode_samples(&samples));
        }
    }
    out
}

#[allow(dead_code)]
fn main() {
    let text = std::io::read_to_string(std::io::stdin()).expect("lines");
    for line in text.lines() {
        println!("{}", answer(line));
    }
}
