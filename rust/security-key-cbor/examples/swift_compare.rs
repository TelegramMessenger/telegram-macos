use std::io::{BufRead, Write};
use std::time::Instant;
use telegram_security_key_cbor::Value;

fn unhex(text: &str) -> Vec<u8> {
    (0..text.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&text[at..at + 2], 16).expect("hex"))
        .collect()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn dump(value: &Value, out: &mut String) {
    match value {
        Value::Unsigned(value) => out.push_str(&format!("u{value};")),
        Value::Negative(value) => out.push_str(&format!("n{value};")),
        Value::Bytes(bytes) => out.push_str(&format!("b{};", hex(bytes))),
        Value::Text(text) => out.push_str(&format!("t{};", hex(text.as_bytes()))),
        Value::List(values) => {
            out.push('[');
            values.iter().for_each(|value| dump(value, out));
            out.push(']');
        }
        Value::Map(entries) => {
            out.push('{');
            let mut sorted: Vec<_> = entries
                .iter()
                .map(|(key, value)| (key.encode(), key, value))
                .collect();
            sorted.sort_by(|a, b| a.0.cmp(&b.0));
            for (_, key, value) in sorted {
                dump(key, out);
                dump(value, out);
                out.push(if Value::Map(entries.clone()).get(key) == Some(value) {
                    '+'
                } else {
                    '!'
                });
            }
            out.push('}');
        }
        Value::Flag(value) => out.push_str(if *value { "T;" } else { "F;" }),
        Value::Null => out.push_str("N;"),
    }
}

fn build<'a>(words: &mut impl Iterator<Item = &'a str>) -> Value {
    let word = words.next().expect("word");
    let rest = &word[1..];
    let number = || rest.parse::<u64>().expect("number");
    match &word[..1] {
        "u" => Value::Unsigned(number()),
        "n" => Value::Negative(number()),
        "b" => Value::Bytes(unhex(rest)),
        "t" => Value::Text(String::from_utf8(unhex(rest)).expect("text")),
        "l" => Value::List((0..number()).map(|_| build(words)).collect()),
        "m" => Value::Map(
            (0..number())
                .map(|_| (build(words), build(words)))
                .collect(),
        ),
        "T" => Value::Flag(true),
        "F" => Value::Flag(false),
        _ => Value::Null,
    }
}

fn main() {
    let arguments: Vec<String> = std::env::args().collect();
    if arguments.len() > 2 {
        let input = std::fs::read(&arguments[2]).expect("input");
        let (mut decode, mut encode, mut check) = (Vec::new(), Vec::new(), 0usize);
        for _ in 0..15 {
            let start = Instant::now();
            let mut value = None;
            for _ in 0..200 {
                value = Value::decode(std::hint::black_box(&input));
                check += usize::from(value.is_some());
            }
            decode.push(start.elapsed().as_secs_f64() * 1e6 / 200.0);
            let Some(value) = value else { continue };
            let start = Instant::now();
            for _ in 0..200 {
                check += std::hint::black_box(&value).encode().len();
            }
            encode.push(start.elapsed().as_secs_f64() * 1e6 / 200.0);
        }
        decode.sort_by(f64::total_cmp);
        encode.sort_by(f64::total_cmp);
        println!(
            "decode {:.3} us, encode {:.3} us, {check}",
            decode[7],
            encode.get(7).copied().unwrap_or(0.0)
        );
        return;
    }
    let mut out = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines() {
        let line = line.expect("line");
        let (mode, rest) = line.split_once(' ').unwrap_or((&line, ""));
        let answer = if mode == "d" {
            Value::decode(&unhex(rest)).map_or_else(
                || "-".to_owned(),
                |value| {
                    let mut text = String::new();
                    dump(&value, &mut text);
                    format!("{text} {}", hex(&value.encode()))
                },
            )
        } else {
            hex(&build(&mut rest.split(' ')).encode())
        };
        writeln!(out, "{answer}").expect("out");
    }
}
