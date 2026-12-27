use crate::wire::{Reader, Writer};
use crate::{MAXIMUM_EVENT_BYTES, MAXIMUM_EVENTS, MAXIMUM_LANGUAGES_LENGTH, MAXIMUM_TEXT_BYTES, MAXIMUM_WORDS};
use std::borrow::Cow;

const WORD_OVERHEAD: usize = 13;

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
    let words = reader.list(MAXIMUM_WORDS - *total, WORD_OVERHEAD, |reader| {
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

fn word_bytes(words: &[Word], remaining: &mut usize) -> Option<usize> {
    *remaining = remaining.checked_sub(words.len())?;
    let mut size = 4;
    for word in words {
        if word.text.len() > MAXIMUM_TEXT_BYTES || !word.start.is_finite() || !word.end.is_finite() {
            return None;
        }
        size += WORD_OVERHEAD + word.text.len();
    }
    Some(size)
}

fn encoded_size(events: &[Event]) -> Option<usize> {
    if events.len() > MAXIMUM_EVENTS {
        return None;
    }
    let mut remaining = MAXIMUM_WORDS;
    let mut size = 4;
    for event in events {
        size += 1 + match event {
            Event::Commit(words) => word_bytes(words, &mut remaining)?,
            Event::Partial { open, tail } => word_bytes(open, &mut remaining)? + word_bytes(tail, &mut remaining)?,
            Event::Language(code) if code.len() <= MAXIMUM_LANGUAGES_LENGTH => 4 + code.len(),
            Event::EndOfTurn { at, probability } if at.is_finite() && probability.is_finite() => 8,
            _ => return None,
        };
        if size > MAXIMUM_EVENT_BYTES {
            return None;
        }
    }
    Some(size)
}

pub fn encode_events(events: &[Event]) -> Option<Vec<u8>> {
    let mut writer = Writer(Vec::with_capacity(encoded_size(events)?));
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
    Some(writer.0)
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
