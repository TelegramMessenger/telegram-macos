use std::fmt::Write;
use telegram_isolated_frame::{Decoder, Frame, Header, Kind, milliseconds};

fn bytes(word: &str) -> Vec<u8> {
    word.as_bytes()[1..]
        .chunks(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).expect("hex"), 16).expect("a byte"))
        .collect()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

pub fn answer(line: &str) -> String {
    let mut words = line.split_ascii_whitespace();
    let kind = words.next().expect("a kind");
    let mut next = || words.next().expect("a word");
    let number = |word: &str| word.parse::<u64>().expect("a number");
    if kind == "m" {
        return milliseconds(f64::from_bits(u64::from_str_radix(next(), 16).expect("bits"))).to_string();
    }
    if kind == "e" {
        let header = Header {
            kind: Kind::new(number(next()) as u8).expect("a kind"),
            generation: number(next()),
            request_id: number(next()),
            operation: number(next()) as u32,
            detail: number(next()) as u32,
            payload_bytes: 0,
        };
        let frame = Frame::<()>::new(header, bytes(next()));
        return format!("{} {}", frame.header.is_canonical(), hex(&frame.encoded().expect("a short payload")));
    }
    let refused = number(next());
    let mut decoder = Decoder::<u8>::new();
    let mut out = String::new();
    for _ in 0..number(next()) {
        match next() {
            "a" => decoder.append(bytes(next())),
            "w" => {
                let attached = number(next()) == 1;
                decoder.append_message(bytes(next()), attached.then_some(7));
            }
            "f" => write!(out, " finish {:?}", decoder.finish()).expect("written"),
            _ => {
                let next = decoder.next_frame(|header| if header.request_id == refused { Err(()) } else { Ok(()) });
                match next {
                    Ok(None) => out.push_str(" none"),
                    Ok(Some(frame)) => write!(
                        out,
                        " frame {} {} {} {} {} {} {}",
                        frame.header.kind as u8,
                        frame.header.generation,
                        frame.header.request_id,
                        frame.header.operation,
                        frame.header.detail,
                        frame.attachments.is_some(),
                        hex(&frame.payload)
                    )
                    .expect("written"),
                    Err(refusal) => write!(out, " {refusal:?}").expect("written"),
                }
            }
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
