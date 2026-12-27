use crate::{Decoder, Encoder, LARGEST_SOUND, Message, RATE, Reader};

fn place(seconds: f64) -> Option<usize> {
    let samples = (seconds * RATE as f64).round();
    (samples < i64::MAX as f64).then_some(samples as usize)
}

pub fn trim(
    bytes: &[u8],
    start: f64,
    end: f64,
    mut message: Message,
    decoder: &mut impl Decoder,
    encoder: &mut impl Encoder,
    output: &mut Vec<u8>,
) -> bool {
    if !start.is_finite() || !end.is_finite() || start < 0.0 || end <= start {
        return false;
    }
    let (Some(start), Some(end), Some(mut reader)) = (place(start), place(end), Reader::open(bytes)) else {
        return false;
    };
    let (mut cursor, mut sound) = (0, [0; LARGEST_SOUND]);
    if end <= start {
        return false;
    }
    while cursor < end {
        let Some(sound) = reader.next(decoder, &mut sound) else { return false };
        let kept = sound.len().min(end - cursor);
        let first = start.saturating_sub(cursor).min(kept);
        if !message.write(&sound[first..kept], encoder, output) {
            return false;
        }
        cursor += sound.len();
    }
    message.finish(encoder, output)
}

pub fn again(
    bytes: &[u8],
    mut message: Message,
    decoder: &mut impl Decoder,
    encoder: &mut impl Encoder,
    output: &mut Vec<u8>,
) -> Option<Message> {
    if bytes.is_empty() {
        return Some(message);
    }
    let (mut reader, mut sound) = (Reader::open(bytes)?, [0; LARGEST_SOUND]);
    while let Some(sound) = reader.next(decoder, &mut sound) {
        if !message.write(sound, encoder, output) {
            return None;
        }
    }
    if !reader.is_at_end() {
        return None;
    }
    message.flush(output);
    Some(message)
}
