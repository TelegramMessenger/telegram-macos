use crate::wire::{Reader, Writer};
use crate::{MAXIMUM_EVENT_BYTES, MAXIMUM_EVENTS, MAXIMUM_LANGUAGES_LENGTH, MAXIMUM_TEXT_BYTES, MAXIMUM_WORDS};
use std::borrow::Cow;

#[derive(Clone, Debug, PartialEq)]
pub struct Word<'a> {
    pub text: Cow<'a, str>,
    pub start: f32,
    pub end: f32,
    pub join: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Event<'a> {
    Commit(Vec<Word<'a>>),
    Partial { open: Vec<Word<'a>>, tail: Vec<Word<'a>> },
    Language(Cow<'a, str>),
    EndOfTurn { at: f32, probability: f32 },
}

fn put_words(words: &[Word], writer: &mut Writer) {
    writer.count(words.len());
    for word in words {
        writer.bytes(word.text.as_bytes());
        writer.put(word.start.to_bits().to_be_bytes());
        writer.put(word.end.to_bits().to_be_bytes());
        writer.put([u8::from(word.join)]);
    }
}

fn read_words<'a>(reader: &mut Reader<'a>, total: &mut usize) -> Option<Vec<Word<'a>>> {
    let words = reader.list(MAXIMUM_WORDS - *total, 13, |reader| {
        Some(Word {
            text: Cow::Borrowed(reader.string(MAXIMUM_TEXT_BYTES)?),
            start: reader.float()?,
            end: reader.float()?,
            join: reader.flag()?,
        })
    })?;
    *total += words.len();
    Some(words)
}

pub fn encode_events(events: &[Event]) -> Option<Vec<u8>> {
    let mut writer = Writer::default();
    writer.count(events.len());
    for event in events {
        match event {
            Event::Commit(words) => {
                writer.put([1]);
                put_words(words, &mut writer);
            }
            Event::Partial { open, tail } => {
                writer.put([2]);
                put_words(open, &mut writer);
                put_words(tail, &mut writer);
            }
            Event::Language(code) => {
                writer.put([3]);
                writer.bytes(code.as_bytes());
            }
            Event::EndOfTurn { at, probability } => {
                writer.put([4]);
                writer.put(at.to_bits().to_be_bytes());
                writer.put(probability.to_bits().to_be_bytes());
            }
        }
    }
    let is_valid = decode_events(&writer.0).is_some();
    is_valid.then_some(writer.0)
}

pub fn decode_events(data: &[u8]) -> Option<Vec<Event<'_>>> {
    if data.len() > MAXIMUM_EVENT_BYTES {
        return None;
    }
    Reader::read(data, |reader| {
        let mut words = 0;
        reader.list(MAXIMUM_EVENTS, 5, |reader| {
            Some(match reader.byte()? {
                1 => Event::Commit(read_words(reader, &mut words)?),
                2 => {
                    let open = read_words(reader, &mut words)?;
                    Event::Partial { open, tail: read_words(reader, &mut words)? }
                }
                3 => Event::Language(Cow::Borrowed(reader.string(MAXIMUM_LANGUAGES_LENGTH)?)),
                4 => Event::EndOfTurn { at: reader.float()?, probability: reader.float()? },
                _ => return None,
            })
        })
    })
}
