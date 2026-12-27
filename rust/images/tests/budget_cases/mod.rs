use std::collections::HashMap;

use telegram_images::pdf_budget::{Dictionary, Measured, Objects, PdfBudget, Refusal, Stream, Value, WorkingSet};
use telegram_images::pdf_scan::PdfStreamScan;

fn hex(text: &str) -> Vec<u8> {
    let digits = text.strip_prefix('x').unwrap_or(text).as_bytes();
    let digit = |byte: u8| (byte as char).to_digit(16).unwrap_or(0) as u8;
    digits.as_chunks::<2>().0.iter().map(|pair| digit(pair[0]) << 4 | digit(pair[1])).collect()
}

fn measured(data: &[u8]) -> Measured {
    match data {
        [a, b, c, d, e, ..] => Measured {
            length: i64::from(u32::from_be_bytes([0, *a, *b, *c])),
            consumed: i64::from(*d),
            complete: e & 1 == 1,
        },
        _ => Measured { length: 0, consumed: 0, complete: false },
    }
}

fn value(token: &str) -> Value {
    let (kind, rest) = token.split_at(1);
    let index = || rest.parse().unwrap_or(0);
    match kind {
        "d" => Value::Dictionary(index()),
        "a" => Value::Array(index()),
        "s" => Value::Stream(index()),
        "n" => Value::Name(hex(rest)),
        "t" => Value::String,
        "i" => Value::Integer(rest.parse().unwrap_or(0)),
        "r" => Value::Real,
        "b" => Value::Boolean(rest == "1"),
        "z" => Value::Null,
        "m" => Value::Missing,
        _ => Value::Unreadable,
    }
}

fn count<'a>(next: &mut impl FnMut() -> &'a str) -> usize {
    next().parse().expect("count")
}

fn outcome(result: Result<(), Refusal>) -> &'static str {
    match result {
        Ok(()) => "ok",
        Err(Refusal::Limit) => "limit",
        Err(Refusal::Busy) => "busy",
    }
}

pub struct Case {
    maximum: i64,
    shared: i64,
    kind: Kind,
}

enum Kind {
    Structures(Vec<u8>),
    Page { input: i64, objects: Objects, encoded: HashMap<usize, Vec<u8>>, page: usize, inline: Vec<(usize, i64)> },
}

impl Case {
    pub fn parse(line: &str) -> Self {
        let mut words = line.split(' ');
        let mut next = || words.next().expect("word");
        let mode = next();
        let maximum = next().parse().expect("maximum");
        let shared = next().parse().expect("shared");
        if mode == "S" {
            return Self { maximum, shared, kind: Kind::Structures(hex(next())) };
        }
        let input = next().parse().expect("input");
        let mut objects = Objects::default();
        for _ in 0..count(&mut next) {
            let entries = (0..count(&mut next))
                .map(|_| (String::from_utf8_lossy(&hex(next())).into_owned(), value(next())))
                .collect();
            objects.dictionaries.push(Dictionary::new(entries));
        }
        for _ in 0..count(&mut next) {
            let items = (0..count(&mut next)).map(|_| value(next())).collect();
            objects.arrays.push(items);
        }
        for _ in 0..count(&mut next) {
            let dictionary = next().parse().ok();
            let image = next();
            objects.streams.push(Stream { dictionary, image_content: (image != "-").then(|| hex(image)) });
        }
        let encoded = (0..count(&mut next)).map(|_| (count(&mut next), hex(next()))).collect();
        let page = count(&mut next);
        let inline = (0..count(&mut next)).map(|_| (count(&mut next), next().parse().expect("bytes"))).collect();
        Self { maximum, shared, kind: Kind::Page { input, objects, encoded, page, inline } }
    }

    pub fn answer(&self) -> String {
        let mut shared = self.shared;
        let mut set = WorkingSet::new(self.maximum, move |more| {
            let fits = more <= shared;
            if fits {
                shared -= more;
            }
            fits
        });
        match &self.kind {
            Kind::Structures(data) => {
                let Some(scan) = PdfStreamScan::parse(data) else { return "noscan".to_owned() };
                let result = set.reserve_structures(&scan, data, |structure, _| measured(&data[structure.start..]));
                format!("{} {}", outcome(result), set.bytes())
            }
            Kind::Page { input, objects, encoded, page, inline } => {
                let mut budget = PdfBudget::new(objects, *input, |data, _| measured(data));
                let mut result = budget.reserve_page(&mut set, *page, encoded);
                for &(stream, bytes) in inline {
                    result = result.and_then(|()| budget.reserve_inline_image(&mut set, stream, bytes));
                }
                let streams: String = budget.content_streams().iter().map(|stream| format!(" {stream}")).collect();
                format!("{} {}{streams}", outcome(result), set.bytes())
            }
        }
    }
}
