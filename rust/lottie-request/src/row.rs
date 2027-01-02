use telegram_isolated_payload::{Reader, Row};

use crate::*;

const REQUEST: u8 = 32;
const REPLY: u8 = 33;
pub fn answer(operation: u8, message: &[u8], automatic_kind: u8) -> Option<Vec<u8>> {
    match operation {
        REQUEST => request(Reader(message)),
        REPLY => reply(Reader(message), automatic_kind),
        _ => None,
    }
}

fn accept(accepted: bool) -> Option<()> {
    accepted.then_some(())
}

fn request(mut input: Reader) -> Option<Vec<u8>> {
    let operation = Operation::from_raw(u32::from(input.byte()?))?;
    let size = usize::try_from(input.integer()?).ok()?;
    let head = input.bytes(usize::MAX)?;
    input.end(())?;
    let mut row = Row::new(head);
    if operation == Operation::Open {
        let mut lengths = Reader(head);
        let options = u32::from_be_bytes(lengths.take()?) as usize;
        let animation = u32::from_be_bytes(lengths.take()?) as usize;
        lengths.end(())?;
        accept(valid_open_lengths(options, animation) && size == 8 + options + animation)?;
        row.word(options as u32);
        row.word(animation as u32);
        return row.finish();
    }
    accept(size == head.len())?;
    match Request::decode(operation, head)? {
        Request::Render { id, batch, colors } => {
            row.integer(id);
            batch.fields().into_iter().for_each(|value| row.word(value.cast_unsigned()));
            row.list(&colors, |row, color| {
                row.text(color.key_path());
                color.channels().into_iter().for_each(|value| row.double(value));
            });
        }
        Request::Close { id } => row.integer(id),
        Request::Identify(prefix) => row.bytes(prefix),
        Request::Open { .. } | Request::WarmUp | Request::DebugStatus => {}
    }
    row.finish()
}

fn reply(mut input: Reader, automatic_kind: u8) -> Option<Vec<u8>> {
    let operation = Operation::from_raw(u32::from(input.byte()?))?;
    let size = usize::try_from(input.integer()?).ok()?;
    let frame_bytes = usize::try_from(input.integer()?).ok()?;
    let tail = input.bytes(OpenReply::BYTES)?;
    input.end(())?;
    accept(tail.len() == size.min(OpenReply::BYTES))?;
    let mut row = Row::new(&[]);
    match operation {
        Operation::Open => {
            accept(size == OpenReply::BYTES)?;
            let reply = OpenReply::decode(tail)?;
            row.integer(reply.id);
            [reply.start, reply.end, reply.fps, reply.width, reply.height]
                .into_iter()
                .for_each(|value| row.word(value.cast_unsigned()));
        }
        Operation::Render => {
            accept(size == frame_bytes.checked_add(TIMING_BYTES)?)?;
            row.double(render_duration(tail.last_chunk::<TIMING_BYTES>()?, 0)?);
        }
        Operation::Close | Operation::WarmUp => accept(size == 0)?,
        Operation::Identify => accept(size == 1 && tail.first().is_some_and(|&kind| kind < automatic_kind))?,
        Operation::DebugStatus => {}
    }
    row.finish()
}
