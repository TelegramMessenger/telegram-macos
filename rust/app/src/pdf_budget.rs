use std::sync::{Mutex, PoisonError};

use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_images::pdf_budget::{Ask, Entry, Key, Message, Object, PdfBudget, Value};

loom_bridge::border! {
    answer telegram_images_pdf_budget_open = open;
}

loom_bridge::border! {
    fill telegram_images_pdf_budget_step = step;
}

fn word(input: &mut &[u8]) -> Option<u64> {
    let (head, rest) = input.split_first_chunk::<8>()?;
    *input = rest;
    Some(u64::from_le_bytes(*head))
}

fn object(input: &mut &[u8]) -> Option<Object> {
    let (identity, count, handle) = (word(input)?, word(input)?, word(input)?);
    Some(Object {
        identity,
        count: usize::try_from(count).ok()?,
        handle,
    })
}

fn entry(input: &mut &[u8]) -> Option<Entry> {
    let (&[key, kind], rest) = input.split_first_chunk()?;
    *input = rest;
    let key = match key {
        0 => Key::Other,
        1 => Key::Content,
        2 => Key::Parent,
        _ => return None,
    };
    let value = match kind {
        0 => Value::Absent,
        1 => Value::Missing,
        2 => Value::Unreadable,
        3 => Value::Null,
        4 => Value::Other,
        5 => Value::Boolean(false),
        6 => Value::Boolean(true),
        7 => Value::Integer(word(input)?.cast_signed()),
        8 => {
            let count = usize::try_from(word(input)?).ok()?;
            let (name, rest) = input.split_at_checked(count)?;
            *input = rest;
            Value::Name(name.to_vec())
        }
        9 => Value::Dictionary(object(input)?),
        10 => Value::Array(object(input)?),
        11 => Value::Stream(object(input)?),
        _ => return None,
    };
    Some((key, value))
}

fn message(input: &[u8]) -> Option<Message> {
    let (&kind, mut input) = input.split_first()?;
    if kind == 2 {
        return Some(Message::Structures(input.to_vec()));
    }
    let mut entries = Vec::new();
    while !input.is_empty() {
        entries.push(entry(&mut input)?);
    }
    if kind == 0 {
        return Some(Message::Reply(entries));
    }
    let mut values = entries.into_iter().map(|(_, value)| value);
    match (values.next()?, values.next(), values.next()) {
        (page, None, None) => Some(Message::Page(page)),
        (stream, Some(Value::Integer(bytes)), None) => Some(Message::InlineImage(stream, bytes)),
        _ => None,
    }
}

fn open(input_bytes: u64, _: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || Some(Mutex::new(PdfBudget::new(i64::try_from(input_bytes).ok()?))),
    )
}

pub fn hidden(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        find::<Mutex<PdfBudget>>(id)?
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .hidden(input)
    })
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((budget, message)) = find::<Mutex<PdfBudget>>(id).zip(message(input)) else {
        return false;
    };
    let Some(asks) = budget
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .step(message)
    else {
        return false;
    };
    let (slots, []) = output.as_chunks_mut::<16>() else {
        return false;
    };
    if asks.len() > slots.len() {
        return false;
    }
    slots.fill([0; 16]);
    for (slot, ask) in slots.iter_mut().zip(asks) {
        let (kind, argument): (u64, u64) = match ask {
            Ask::Done => (1, 0),
            Ask::Refuse => (12, 0),
            Ask::Reserve(bytes) => (2, bytes.cast_unsigned()),
            Ask::Content(stream) => (3, stream),
            Ask::Dictionary(dictionary) => (4, dictionary),
            Ask::List(list, start) => (5 | (start as u64) << 8, list),
            Ask::Names(list) => (6, list),
            Ask::Stream(stream) => (7, stream),
            Ask::Parameters(dictionary) => (8, dictionary),
            Ask::Ancestor(dictionary) => (9, dictionary),
            Ask::Measure(stream) => (10, stream),
            Ask::Image(stream) => (11, stream),
            Ask::Inflate(start, end) => (13 | (start as u64) << 8, end as u64),
        };
        slot[..8].copy_from_slice(&kind.to_le_bytes());
        slot[8..].copy_from_slice(&argument.to_le_bytes());
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(kind: u8, words: &[u64]) -> Vec<u8> {
        [
            vec![0, kind],
            words.iter().flat_map(|word| word.to_le_bytes()).collect(),
        ]
        .concat()
    }

    #[test]
    fn a_message_is_read_whole_or_refused() {
        let page = words(9, &[7, 2, 0]);
        assert!(matches!(
            message(&[&[1], &page[..]].concat()),
            Some(Message::Page(Value::Dictionary(_)))
        ));
        let inline = [&[1], &words(11, &[7, 0, 0])[..], &words(7, &[5])].concat();
        assert!(matches!(
            message(&inline),
            Some(Message::InlineImage(Value::Stream(_), 5))
        ));
        assert!(matches!(message(&[0]), Some(Message::Reply(entries)) if entries.is_empty()));
        for end in 1..page.len() {
            assert!(message(&[&[0], &page[..end]].concat()).is_none(), "{end}");
        }
        let refused = [
            vec![],
            vec![1],
            vec![0, 3, 0],
            vec![0, 0, 12],
            [vec![0], words(8, &[u64::MAX])].concat(),
        ];
        assert!(refused.iter().all(|input| message(input).is_none()));
    }

    #[test]
    fn a_reply_without_a_question_ends_the_session() {
        let mut budget = PdfBudget::new(1);
        assert!(budget.step(Message::Reply(Vec::new())).is_none());
        let page = Value::Dictionary(Object {
            identity: 1,
            count: 0,
            handle: 0,
        });
        assert!(budget.step(Message::Page(page)).is_none());
    }
}
