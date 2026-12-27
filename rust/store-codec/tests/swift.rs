use std::fmt::Write;
use telegram_store_codec::{Limits, MAX_DEPTH, Refusal, Value, decode, decode_blob, encode};

fn bytes(text: &str) -> Vec<u8> {
    (0..text.len() / 2)
        .map(|at| u8::from_str_radix(&text[2 * at..2 * at + 2], 16).unwrap())
        .collect()
}

fn hex(data: &[u8]) -> String {
    data.iter().fold(String::new(), |mut out, byte| {
        write!(out, "{byte:02x}").unwrap();
        out
    })
}

fn until<'a>(text: &mut &'a str, end: char) -> &'a str {
    let (head, tail) = text.split_once(end).unwrap();
    *text = tail;
    head
}

fn owned(text: &str) -> String {
    String::from_utf8(bytes(text)).unwrap()
}

fn parse(text: &mut &str) -> Value<'static> {
    let tag = text.as_bytes()[0];
    *text = &text[1..];
    match tag {
        b't' => Value::Bool(true),
        b'f' => Value::Bool(false),
        b'i' => Value::Int(until(text, ';').parse().unwrap()),
        b'd' => Value::Double(f64::from_bits(
            u64::from_str_radix(until(text, ';'), 16).unwrap(),
        )),
        b's' => Value::String(owned(until(text, ';')).into()),
        b'[' => {
            let mut items = Vec::new();
            while !text.starts_with(']') {
                items.push(parse(text));
            }
            *text = &text[1..];
            Value::List(items)
        }
        b'{' => {
            let mut fields = Vec::new();
            while !text.starts_with('}') {
                let key = owned(until(text, ':'));
                fields.push((key.into(), parse(text)));
            }
            *text = &text[1..];
            Value::Record(fields)
        }
        _ => Value::Null,
    }
}

fn describe(value: &Value, out: &mut String) {
    match value {
        Value::Null => out.push('n'),
        Value::Bool(flag) => out.push(if *flag { 't' } else { 'f' }),
        Value::Int(number) => write!(out, "i{number};").unwrap(),
        Value::Double(number) => write!(out, "d{:x};", number.to_bits()).unwrap(),
        Value::String(text) => write!(out, "s{};", hex(text.as_bytes())).unwrap(),
        Value::List(items) => {
            out.push('[');
            items.iter().for_each(|item| describe(item, out));
            out.push(']');
        }
        Value::Record(fields) => {
            out.push('{');
            for (key, item) in fields {
                write!(out, "{}:", hex(key.as_bytes())).unwrap();
                describe(item, out);
            }
            out.push('}');
        }
    }
}

const LEFT: &str = "left to Swift";

fn refused(refusal: Refusal) -> &'static str {
    match refusal {
        Refusal::Unordered => LEFT,
        _ => "nil",
    }
}

fn answer(case: &str) -> String {
    let mut parts = case.split(' ');
    let kind = parts.next().unwrap();
    let mut next = || parts.next().unwrap();
    let mut out = String::new();
    match kind {
        "d" => match decode(&bytes(next())) {
            Ok(value) => describe(&value, &mut out),
            Err(refusal) => out.push_str(refused(refusal)),
        },
        "e" => {
            let limit = next().parse().unwrap();
            match encode(&parse(&mut next()), limit) {
                Ok(data) => out = hex(&data),
                Err(Refusal::Quota) => out.push_str("quota"),
                Err(Refusal::Value) => out.push_str("value"),
                Err(Refusal::Unordered) => out.push_str(LEFT),
            }
        }
        _ => {
            let limits = Limits {
                max_keys: next().parse().unwrap(),
                max_key_bytes: next().parse().unwrap(),
            };
            match decode_blob(&bytes(next()), limits) {
                Ok(entries) => {
                    for entry in entries {
                        write!(out, "{}=", hex(entry.key.as_bytes())).unwrap();
                        describe(&entry.value, &mut out);
                        write!(out, "@{}..{};", entry.bytes.start, entry.bytes.end).unwrap();
                    }
                }
                Err(refusal) => out.push_str(refused(refusal)),
            }
        }
    }
    out
}

#[test]
fn gives_the_answers_of_swift() {
    let recorded = match std::env::var_os("STORE_CODEC_CASES") {
        Some(path) => std::fs::read_to_string(path).unwrap(),
        None => include_str!("swift.tsv").to_owned(),
    };
    let (mut left, mut different) = (0, Vec::new());
    for (line, row) in recorded.lines().enumerate() {
        let (case, expected) = row.split_once('\t').unwrap();
        let ours = answer(case);
        if ours == LEFT {
            left += 1;
        } else if ours != expected {
            different.push(format!(
                "case {line}: {case}\n  Rust {ours}\n  Swift {expected}"
            ));
        }
    }
    println!("{left} cases left to Swift, {} differ", different.len());
    assert!(
        different.is_empty(),
        "{}",
        different[..different.len().min(5)].join("\n")
    );
}

fn nested(depth: usize) -> Value<'static> {
    (0..depth).fold(Value::Null, |value, _| Value::List(vec![value]))
}

#[test]
fn keeps_each_limit_and_refuses_one_above() {
    let fits = |value: &Value| encode(value, usize::MAX).map(|data| decode(&data).is_ok());
    assert_eq!(fits(&nested(MAX_DEPTH)), Ok(true));
    assert_eq!(fits(&nested(MAX_DEPTH + 1)), Err(Refusal::Value));
    let list = |count| Value::List(vec![Value::Null; count]);
    assert_eq!(fits(&list(99_999)), Ok(true));
    assert_eq!(fits(&list(100_000)), Err(Refusal::Value));
    let text = |count| Value::String("a".repeat(count).into());
    assert_eq!(fits(&text(1_048_576)), Ok(true));
    assert_eq!(fits(&text(1_048_577)), Err(Refusal::Value));
    assert_eq!(encode(&text(3), 5).map(|data| data.len()), Ok(5));
    assert_eq!(encode(&text(3), 4), Err(Refusal::Quota));
    let mut deep = [6, 1].repeat(MAX_DEPTH + 1);
    deep.push(0);
    assert!(decode(&deep).is_err());
    let many = |count: usize, head: [u8; 4]| [head.to_vec(), vec![0; count]].concat();
    assert!(decode(&many(99_999, [6, 0x9f, 0x8d, 0x06])).is_ok());
    assert!(decode(&many(100_000, [6, 0xa0, 0x8d, 0x06])).is_err());
    let long = |head: [u8; 4], count: usize| [head.to_vec(), vec![b'a'; count]].concat();
    assert!(decode(&long([5, 0x80, 0x80, 0x40], 1_048_576)).is_ok());
    assert!(decode(&long([5, 0x81, 0x80, 0x40], 1_048_577)).is_err());
}

#[test]
fn damaged_and_random_bytes_are_refused_without_a_panic() {
    let limits = Limits {
        max_keys: 5000,
        max_key_bytes: 256,
    };
    let whole = b"LST1\x01\x01k\x06\x02\x07\x01\x01a\x05\x02hi\x04\0\0\0\0\0\0\xf0\x3f";
    assert!(decode_blob(whole, limits).is_ok());
    for length in 0..whole.len() {
        assert!(decode_blob(&whole[..length], limits).is_err());
    }
    let mut state = 0x9e37_79b9_7f4a_7c15_u64;
    let mut random = move || {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        state
    };
    for _ in 0..200_000 {
        let mut data = whole.to_vec();
        for _ in 0..1 + random() % 4 {
            let at = random() as usize % data.len();
            data[at] = random() as u8;
        }
        data.truncate(1 + random() as usize % data.len());
        let _ = decode_blob(&data, limits);
        let _ = decode(&data[4.min(data.len())..]);
    }
}
