mod rules;

use std::collections::HashMap;

use telegram_images::pdf_budget::{
    Ask, Entry, Key, LIST_PART, Measured, Message, Object, PARSED_OBJECT_FACTOR, PdfBudget, Refusal, Value, WorkingSet,
};
use telegram_images::pdf_image::PdfImageHeader;
use telegram_images::pdf_scan::{PdfStreamScan, hides_filter};

const STREAM: [(&str, &str); 7] = [
    ("Subtype", ""),
    ("PatternType", ""),
    ("Width", "W"),
    ("Height", "H"),
    ("BitsPerComponent", "BPC"),
    ("Filter", "F"),
    ("DecodeParms", "DP"),
];
const PARAMETERS: [&str; 6] = ["Predictor", "Columns", "Colors", "BitsPerComponent", "Rows", "EndOfBlock"];

struct Stream {
    dictionary: Option<usize>,
    image_content: Option<Vec<u8>>,
}

#[derive(Default)]
struct Objects {
    dictionaries: Vec<Vec<(String, Value)>>,
    arrays: Vec<Vec<Value>>,
    streams: Vec<Stream>,
}

struct Reader<'a> {
    objects: &'a Objects,
    encoded: &'a HashMap<usize, Vec<u8>>,
    content: Vec<u64>,
    inflated: Option<Measured>,
    missing_is_listed_as_null: bool,
}

impl Reader<'_> {
    fn counted(&self, value: &Value) -> Value {
        match value {
            Value::Dictionary(at) => self.dictionary(at.handle as usize),
            Value::Array(at) => Value::Array(Object { count: self.objects.arrays[at.handle as usize].len(), ..*at }),
            value => value.clone(),
        }
    }

    fn dictionary(&self, at: usize) -> Value {
        Value::Dictionary(Object { count: self.objects.dictionaries[at].len(), ..object(at) })
    }

    fn look(&self, dictionary: usize, keys: &[&str]) -> Vec<Value> {
        let entries = &self.objects.dictionaries[dictionary];
        let find = |key: &&str| entries.iter().find(|(name, _)| name == key);
        keys.iter().map(|key| find(key).map_or(Value::Absent, |(_, value)| self.counted(value))).collect()
    }

    fn reply(&mut self, set: &mut WorkingSet, ask: Ask) -> Result<Vec<Value>, Refusal> {
        let numbers = |numbers: &[i64]| numbers.iter().copied().map(Value::Integer).collect();
        Ok(match ask {
            Ask::List(at, start) => {
                let part = self.objects.arrays[at as usize].iter().skip(start).take(LIST_PART);
                part.map(|value| self.counted(value)).collect()
            }
            Ask::Names(at) => self.objects.arrays[at as usize].clone(),
            Ask::Stream(at) => {
                let Some(dictionary) = self.objects.streams[at as usize].dictionary else { return Ok(Vec::new()) };
                let encoded = self.encoded.get(&(at as usize));
                let encoded = encoded.map_or(Value::Absent, |data| Value::Integer(data.len() as i64));
                let values = STREAM.iter().map(|&(key, alternate)| {
                    let [value, other] = [key, alternate].map(|key| self.look(dictionary, &[key]).remove(0));
                    if value == Value::Absent { other } else { value }
                });
                [self.dictionary(dictionary), encoded].into_iter().chain(values).collect()
            }
            Ask::Parameters(at) => self.look(at as usize, &PARAMETERS),
            Ask::Ancestor(at) => self.look(at as usize, &["Resources", "Parent"]),
            Ask::Measure(at) => {
                let data = &self.encoded[&(at as usize)];
                if hides_filter(data) {
                    return Ok(Vec::new());
                }
                let measured = set.measure(2, |_| self.inflated.unwrap_or_else(|| measured(data)))?;
                if measured.complete { numbers(&[measured.length, measured.consumed]) } else { Vec::new() }
            }
            Ask::Image(at) => {
                let header = self.objects.streams[at as usize].image_content.as_deref().and_then(PdfImageHeader::parse);
                header.map_or(Vec::new(), |header| numbers(&[header.width, header.height, header.bits_per_component]))
            }
            _ => unreachable!(),
        })
    }

    fn run(&mut self, budget: &mut PdfBudget, set: &mut WorkingSet, mut message: Message) -> Result<(), Refusal> {
        loop {
            let mut reply = Vec::new();
            for ask in budget.step(message).ok_or(Refusal::Limit)? {
                match ask {
                    Ask::Done => return Ok(()),
                    Ask::Refuse => return Err(Refusal::Limit),
                    Ask::Reserve(bytes) => set.reserve(bytes)?,
                    Ask::Content(stream) => self.content.push(stream),
                    Ask::Dictionary(at) => reply = self.entries(at as usize),
                    ask => reply = self.reply(set, ask)?.into_iter().map(|value| (Key::Other, value)).collect(),
                }
            }
            message = Message::Reply(reply);
        }
    }

    fn entries(&self, dictionary: usize) -> Vec<Entry> {
        let key = |key: &str| match key {
            "Contents" | "CharProcs" => Key::Content,
            "Parent" => Key::Parent,
            _ => Key::Other,
        };
        let value = |value: &Value| match value {
            Value::Missing | Value::Unreadable if self.missing_is_listed_as_null => Value::Null,
            value => self.counted(value),
        };
        self.objects.dictionaries[dictionary].iter().map(|(name, entry)| (key(name), value(entry))).collect()
    }
}

fn object(at: usize) -> Object {
    Object { identity: at as u64, count: 0, handle: at as u64 }
}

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
    let index = || object(rest.parse().unwrap_or(0));
    match kind {
        "d" => Value::Dictionary(index()),
        "a" => Value::Array(index()),
        "s" => Value::Stream(index()),
        "n" => Value::Name(hex(rest)),
        "t" | "r" => Value::Other,
        "i" => Value::Integer(rest.parse().unwrap_or(0)),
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

fn structures(data: &[u8], set: &mut WorkingSet, inflated: Option<Measured>) -> Result<(), Refusal> {
    let mut budget = PdfBudget::new(data.len() as i64);
    let mut message = Message::structures(data);
    loop {
        let mut reply = Vec::new();
        for ask in budget.step(message).ok_or(Refusal::Limit)? {
            match ask {
                Ask::Done => return Ok(()),
                Ask::Reserve(bytes) => set.reserve(bytes)?,
                Ask::Inflate(start, end) => {
                    assert!(start <= end && end <= data.len());
                    let measured =
                        set.measure(PARSED_OBJECT_FACTOR, |_| inflated.unwrap_or_else(|| measured(&data[start..])))?;
                    let numbers = [measured.length, measured.consumed].map(Value::Integer);
                    reply = numbers
                        .into_iter()
                        .chain([Value::Boolean(measured.complete)])
                        .map(|value| (Key::Other, value))
                        .collect();
                }
                _ => return Err(Refusal::Limit),
            }
        }
        message = Message::Reply(reply);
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
            objects.dictionaries.push(entries);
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
                if PdfStreamScan::parse(data).is_none() {
                    return "noscan".to_owned();
                }
                let result = structures(data, &mut set, None);
                format!("{} {}", outcome(result), set.bytes())
            }
            Kind::Page { input, objects, encoded, page, inline } => {
                let mut budget = PdfBudget::new(*input);
                let mut reader =
                    Reader { objects, encoded, content: Vec::new(), inflated: None, missing_is_listed_as_null: false };
                let mut result = reader.run(&mut budget, &mut set, Message::Page(reader.dictionary(*page)));
                for &(stream, bytes) in inline {
                    let message = Message::InlineImage(Value::Stream(object(stream)), bytes);
                    result = result.and_then(|()| reader.run(&mut budget, &mut set, message));
                }
                let streams: String = reader.content.iter().map(|stream| format!(" {stream}")).collect();
                format!("{} {}{streams}", outcome(result), set.bytes())
            }
        }
    }
}
