use std::borrow::Cow;
use telegram_caption_wire::{
    Call, Event, MAXIMUM_APPEND_SAMPLES, MAXIMUM_EVENTS, MAXIMUM_MODEL_BYTES, MAXIMUM_PART_BYTES, MAXIMUM_WORDS,
    ModelPart, Operation, Refusal, Reply, Request, Word, decode_events as wire_decode_events, decode_samples_into_ne,
    encode_events as wire_encode_events, encode_ne_samples_into,
};

const QUAD_SIZE: usize = 16;
const REQUEST_PACKET_SIZE: usize = 40;

fn write_u32(out: &mut [u8], offset: usize, value: u32) {
    out[offset..offset + 4].copy_from_slice(&value.to_ne_bytes());
}

fn write_quad(out: &mut [u8], index: usize, a: u32, b: u32, c: u32, d: u32) {
    let o = index * QUAD_SIZE;
    for (i, v) in [a, b, c, d].into_iter().enumerate() {
        write_u32(out, o + i * 4, v);
    }
}

fn slice_range(base: &[u8], sub: &[u8]) -> Option<(u32, u32)> {
    if sub.is_empty() {
        return Some((0, 0));
    }
    let offset = (sub.as_ptr() as usize).checked_sub(base.as_ptr() as usize)?;
    if offset.checked_add(sub.len())? > base.len() {
        return None;
    }
    Some((u32::try_from(offset).ok()?, u32::try_from(sub.len()).ok()?))
}

struct PackedReader<'a>(&'a [u8]);

impl<'a> PackedReader<'a> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (head, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(*head)
    }

    fn u8(&mut self) -> Option<u8> { Some(self.take::<1>()?[0]) }
    fn u32(&mut self) -> Option<u32> { Some(u32::from_le_bytes(self.take()?)) }
    fn i32(&mut self) -> Option<i32> { Some(i32::from_le_bytes(self.take()?)) }
    fn u64(&mut self) -> Option<u64> { Some(u64::from_le_bytes(self.take()?)) }
    fn i64(&mut self) -> Option<i64> { Some(i64::from_le_bytes(self.take()?)) }

    fn str(&mut self) -> Option<&'a str> {
        let len = self.u32()? as usize;
        let (bytes, rest) = self.0.split_at_checked(len)?;
        self.0 = rest;
        std::str::from_utf8(bytes).ok()
    }

    fn words(&mut self, total: &mut usize) -> Option<Vec<Word<'a>>> {
        let count = self.u32()? as usize;
        if count > MAXIMUM_WORDS.saturating_sub(*total) || count > self.0.len() / 13 {
            return None;
        }
        *total += count;
        (0..count)
            .map(|_| {
                let text = Cow::Borrowed(self.str()?);
                let (start, end) = (f32::from_bits(self.u32()?), f32::from_bits(self.u32()?));
                let join = match self.u8()? { 0 => false, 1 => true, _ => return None };
                Some(Word { text, start, end, join })
            })
            .collect()
    }

    fn events(&mut self) -> Option<Vec<Event<'a>>> {
        let count = self.u32()? as usize;
        if count > MAXIMUM_EVENTS || count > self.0.len() / 5 {
            return None;
        }
        let mut total = 0usize;
        let out: Option<Vec<_>> = (0..count)
            .map(|_| match self.u8()? {
                1 => Some(Event::Commit(self.words(&mut total)?)),
                2 => {
                    let open = self.words(&mut total)?;
                    Some(Event::Partial { open, tail: self.words(&mut total)? })
                }
                3 => Some(Event::Language(Cow::Borrowed(self.str()?))),
                4 => Some(Event::EndOfTurn { at: f32::from_bits(self.u32()?), probability: f32::from_bits(self.u32()?) }),
                _ => None,
            })
            .collect();
        self.0.is_empty().then_some(out?)
    }
}

fn flatten_events(base: &[u8], events: &[Event<'_>]) -> Option<(Vec<[u32; 4]>, usize)> {
    let word_count: usize = events
        .iter()
        .map(|e| match e {
            Event::Commit(w) => w.len(),
            Event::Partial { open, tail } => open.len() + tail.len(),
            _ => 0,
        })
        .sum();
    let mut quads = Vec::with_capacity(events.len() + word_count);
    for event in events {
        match event {
            Event::Commit(w) => quads.push([1, w.len() as u32, 0, 0]),
            Event::Partial { open, tail } => quads.push([2, open.len() as u32, tail.len() as u32, 0]),
            Event::Language(code) => {
                let (off, len) = slice_range(base, code.as_bytes())?;
                quads.push([3, off, len, 0]);
            }
            Event::EndOfTurn { at, probability } => quads.push([4, at.to_bits(), probability.to_bits(), 0]),
        }
    }
    for event in events {
        let mut push_words = |words: &[Word<'_>]| -> Option<()> {
            for word in words {
                let (off, len) = slice_range(base, word.text.as_bytes())?;
                quads.push([off, (len << 1) | u32::from(word.join), word.start.to_bits(), word.end.to_bits()]);
            }
            Some(())
        };
        match event {
            Event::Commit(w) => push_words(w)?,
            Event::Partial { open, tail } => {
                push_words(open)?;
                push_words(tail)?;
            }
            _ => {}
        }
    }
    Some((quads, word_count))
}

fn emit_quads(quads: &[[u32; 4]], output: &mut [u8], start_quad: usize) -> Option<u64> {
    if start_quad + quads.len() <= output.len() / QUAD_SIZE {
        for (i, &[a, b, c, d]) in quads.iter().enumerate() {
            write_quad(output, start_quad + i, a, b, c, d);
        }
        return Some(0);
    }
    let mut raw = vec![0u8; quads.len() * QUAD_SIZE];
    for (i, &[a, b, c, d]) in quads.iter().enumerate() {
        write_quad(&mut raw, i, a, b, c, d);
    }
    let kept = loom_bridge::bytes(|| Some(raw));
    (kept.state == 0 && kept.id != 0).then_some(kept.id)
}

fn write_framed(output: &mut [u8], session: Option<u64>, body: &[u8]) -> bool {
    let prefix = if session.is_some() { 8 } else { 0 };
    let total = prefix + body.len();
    if output.len() < 4 + total {
        return false;
    }
    output[0..4].copy_from_slice(&(total as u32).to_le_bytes());
    if let Some(id) = session {
        output[4..12].copy_from_slice(&id.to_be_bytes());
    }
    output[4 + prefix..4 + total].copy_from_slice(body);
    true
}

pub fn encode_samples(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    encode_ne_samples_into(input, output)
}

pub fn decode_samples(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    decode_samples_into_ne(input, output)
}

pub fn encode_events(mode: u64, input: &[u8], output: &mut [u8]) -> bool {
    let mut reader = PackedReader(input);
    let encoded = match mode {
        0 => reader.events().and_then(|events| wire_encode_events(&events)),
        1 => (|| {
            let (stream, sequence, events) = (reader.i64()?, reader.u32()?, reader.events()?);
            Reply::Transcript { stream, sequence, events }.encode()
        })(),
        _ => None,
    };
    let Some(bytes) = encoded.filter(|bytes| bytes.len() == output.len()) else {
        return false;
    };
    output.copy_from_slice(&bytes);
    true
}

pub fn decode_events(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() < QUAD_SIZE {
        return false;
    }
    let Some(events) = wire_decode_events(input) else {
        return false;
    };
    let Some((quads, word_count)) = flatten_events(input, &events) else {
        return false;
    };
    let Some(handle) = emit_quads(&quads, output, 1) else {
        return false;
    };
    write_quad(output, 0, events.len() as u32, word_count as u32, handle as u32, (handle >> 32) as u32);
    true
}

pub fn take_quads(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let Some(raw) = loom_bridge::find::<Vec<u8>>(id).filter(|raw| raw.len() == output.len()) else {
        return false;
    };
    output.copy_from_slice(&raw);
    true
}

fn write_request_packet(output: &mut [u8], session: u64, stream: i64, words: [u32; 5]) -> bool {
    if output.len() < REQUEST_PACKET_SIZE {
        return false;
    }
    output[0..8].copy_from_slice(&session.to_ne_bytes());
    output[8..16].copy_from_slice(&stream.to_ne_bytes());
    for (i, v) in words.into_iter().enumerate() {
        write_u32(output, 16 + i * 4, v);
    }
    write_u32(output, 36, 0);
    true
}

fn decode_wire_request(has_session: bool, operation: Operation, bytes: &[u8]) -> Option<(u64, Request)> {
    if has_session {
        Call::decode(operation, bytes).map(|c| (c.session, c.request))
    } else {
        Request::decode(operation, bytes).map(|r| (0, r))
    }
}

pub fn decode_request(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let has_session = (id >> 56) != 0;
    let Some(operation) = Operation::new(((id >> 48) & 0xFF) as u32) else {
        return false;
    };
    let total_len = (id & 0x0000_FFFF_FFFF_FFFF) as usize;
    let hdr_off = if has_session { 8 } else { 0 };
    if matches!(operation, Operation::ModelPart | Operation::Append) {
        let (hdr_len, dummy) = if operation == Operation::ModelPart { (hdr_off + 9, 1usize) } else { (hdr_off + 16, 4usize) };
        if input.len() != hdr_len || total_len > hdr_off + operation.maximum_request_bytes() {
            return false;
        }
        let real_len = u32::from_be_bytes(input[hdr_len - 4..hdr_len].try_into().unwrap()) as usize;
        let valid_len = if operation == Operation::ModelPart {
            (1..=MAXIMUM_PART_BYTES).contains(&real_len)
        } else {
            real_len % 4 == 0 && (1..=MAXIMUM_APPEND_SAMPLES).contains(&(real_len / 4))
        };
        if !valid_len || hdr_len.checked_add(real_len) != Some(total_len) {
            return false;
        }
        let mut probe = [0u8; 28];
        probe[..hdr_len - 4].copy_from_slice(&input[..hdr_len - 4]);
        probe[hdr_len - 4..hdr_len].copy_from_slice(&(dummy as u32).to_be_bytes());
        let Some((session, req)) = decode_wire_request(has_session, operation, &probe[..hdr_len + dummy]) else {
            return false;
        };
        return match req {
            Request::ModelPart { part, offset, .. } => {
                write_request_packet(output, session, 0, [part as u32, offset as u32, 0, hdr_len as u32, real_len as u32])
            }
            Request::Append { stream, sequence, .. } => {
                write_request_packet(output, session, stream, [sequence, 0, 0, hdr_len as u32, real_len as u32])
            }
            _ => false,
        };
    }
    if input.len() != total_len {
        return false;
    }
    let Some((session, request)) = decode_wire_request(has_session, operation, input) else {
        return false;
    };
    match request {
        Request::BeginLoad { recognizer_bytes, voice_detector_bytes, threads } => {
            write_request_packet(output, session, 0, [recognizer_bytes as u32, voice_detector_bytes as u32, threads as u32, 0, 0])
        }
        Request::FinishLoad | Request::Release => write_request_packet(output, session, 0, [0; 5]),
        Request::Open { stream, languages } => {
            write_request_packet(output, session, stream, [0, 0, 0, (hdr_off + 12) as u32, languages.len() as u32])
        }
        Request::Finish { stream, sequence } => write_request_packet(output, session, stream, [sequence, 0, 0, 0, 0]),
        Request::Close { stream } => write_request_packet(output, session, stream, [0; 5]),
        _ => false,
    }
}

pub fn encode_request(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let has_session = (id >> 56) != 0;
    let Some(operation) = Operation::new(((id >> 48) & 0xFF) as u32) else {
        return false;
    };
    let mut reader = PackedReader(input);
    let (Some(session), Some(stream), Some(a), Some(b), Some(c)) =
        (reader.u64(), reader.i64(), reader.u64(), reader.u64(), reader.i32())
    else {
        return false;
    };
    let session_opt = has_session.then_some(session);
    match operation {
        Operation::ModelPart => {
            if !reader.0.is_empty() {
                return false;
            }
            let part = match a { 1 => ModelPart::Recognizer, 2 => ModelPart::VoiceDetector, _ => return false };
            let (Ok(offset), Ok(len)) = (usize::try_from(b as i64), usize::try_from(stream)) else { return false };
            if offset > MAXIMUM_MODEL_BYTES || !(1..=MAXIMUM_PART_BYTES).contains(&len) {
                return false;
            }
            let mut header = [0u8; 9];
            header[0] = part as u8;
            header[1..5].copy_from_slice(&(offset as u32).to_be_bytes());
            header[5..9].copy_from_slice(&(len as u32).to_be_bytes());
            write_framed(output, session_opt, &header)
        }
        Operation::Append => {
            if !reader.0.is_empty() {
                return false;
            }
            let (Ok(sequence), Ok(len)) = (u32::try_from(a), usize::try_from(b as i64)) else { return false };
            if stream <= 0 || len % 4 != 0 || !(1..=MAXIMUM_APPEND_SAMPLES).contains(&(len / 4)) {
                return false;
            }
            let mut header = [0u8; 16];
            header[0..8].copy_from_slice(&stream.to_be_bytes());
            header[8..12].copy_from_slice(&sequence.to_be_bytes());
            header[12..16].copy_from_slice(&(len as u32).to_be_bytes());
            write_framed(output, session_opt, &header)
        }
        _ => {
            let request = match operation {
                Operation::Open => {
                    let Ok(languages) = std::str::from_utf8(reader.0) else { return false };
                    Request::Open { stream, languages: languages.to_owned() }
                }
                _ if !reader.0.is_empty() => return false,
                Operation::BeginLoad => {
                    let (Ok(rec), Ok(vad)) = (usize::try_from(a as i64), usize::try_from(b as i64)) else { return false };
                    Request::BeginLoad { recognizer_bytes: rec, voice_detector_bytes: vad, threads: c }
                }
                Operation::FinishLoad => Request::FinishLoad,
                Operation::Finish => {
                    let Ok(sequence) = u32::try_from(a) else { return false };
                    Request::Finish { stream, sequence }
                }
                Operation::Close => Request::Close { stream },
                Operation::Release => Request::Release,
                Operation::ModelPart | Operation::Append => return false,
            };
            let encoded = if has_session { Call { session, request }.encode() } else { request.encode() };
            encoded.is_some_and(|bytes| write_framed(output, None, &bytes))
        }
    }
}

pub fn encode_reply(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let mut reader = PackedReader(input);
    let reply = match reader.u8() {
        Some(0) if reader.0.is_empty() => Reply::Accepted,
        Some(1) => {
            let Some(count) = reader.u32().map(|n| n as usize).filter(|&n| n <= reader.0.len() / 4) else { return false };
            let Some(codes) = (0..count).map(|_| reader.str().map(str::to_owned)).collect::<Option<Vec<_>>>() else { return false };
            if !reader.0.is_empty() { return false }
            Reply::Languages(codes)
        }
        Some(3) => {
            let Ok(reason) = std::str::from_utf8(reader.0) else { return false };
            Reply::LoadFailed(reason.to_owned())
        }
        Some(4) => {
            let refusal = match reader.u8() {
                Some(1) => Refusal::Malformed,
                Some(2) => Refusal::Busy,
                Some(3) => Refusal::ModelMissing,
                Some(4) => Refusal::StreamUnavailable,
                Some(5) => Refusal::OutOfOrder,
                Some(6) => Refusal::ResultTooLarge,
                _ => return false,
            };
            if !reader.0.is_empty() { return false }
            Reply::Refused(refusal)
        }
        _ => return false,
    };
    reply.encode().is_some_and(|bytes| write_framed(output, None, &bytes))
}

pub fn decode_reply(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() < 8 || output.len() < 2 * QUAD_SIZE {
        return false;
    }
    let Some(operation) = Operation::new((id >> 32) as u32) else { return false };
    let (sequence, stream) = (id as u32, i64::from_le_bytes(input[..8].try_into().unwrap()));
    let request = match operation {
        Operation::BeginLoad => Request::BeginLoad { recognizer_bytes: 1, voice_detector_bytes: 1, threads: 1 },
        Operation::ModelPart => Request::ModelPart { part: ModelPart::Recognizer, offset: 0, bytes: Vec::new() },
        Operation::FinishLoad => Request::FinishLoad,
        Operation::Open => Request::Open { stream: 1, languages: String::new() },
        Operation::Append => Request::Append { stream, sequence, samples: Vec::new() },
        Operation::Finish => Request::Finish { stream, sequence },
        Operation::Close => Request::Close { stream: 1 },
        Operation::Release => Request::Release,
    };
    let Some(reply) = Reply::decode(&input[8..], &request) else { return false };
    match reply {
        Reply::Accepted => {
            write_quad(output, 0, 0, 0, 0, 0);
            write_quad(output, 1, 0, 0, 0, 0);
            true
        }
        Reply::Languages(codes) => {
            let mut pos = 13u32;
            let quads: Vec<[u32; 4]> = codes
                .iter()
                .map(|c| {
                    pos += 4;
                    let q = [pos, c.len() as u32, 0, 0];
                    pos += c.len() as u32;
                    q
                })
                .collect();
            let Some(handle) = emit_quads(&quads, output, 2) else { return false };
            write_quad(output, 0, 1, codes.len() as u32, 0, handle as u32);
            write_quad(output, 1, (handle >> 32) as u32, 0, 0, 0);
            true
        }
        Reply::Transcript { stream, sequence, events } => {
            let Some((quads, word_count)) = flatten_events(input, &events) else { return false };
            let Some(handle) = emit_quads(&quads, output, 2) else { return false };
            let s = stream as u64;
            write_quad(output, 0, 2, events.len() as u32, word_count as u32, handle as u32);
            write_quad(output, 1, (handle >> 32) as u32, s as u32, (s >> 32) as u32, sequence);
            true
        }
        Reply::LoadFailed(reason) => {
            write_quad(output, 0, 3, 0, 0, 0);
            write_quad(output, 1, 0, 13, reason.len() as u32, 0);
            true
        }
        Reply::Refused(refusal) => {
            write_quad(output, 0, 4, 0, 0, 0);
            write_quad(output, 1, 0, refusal as u32, 0, 0);
            true
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read_u32(bytes: &[u8], offset: usize) -> u32 {
        u32::from_ne_bytes(bytes[offset..offset + 4].try_into().unwrap())
    }

    #[test]
    fn bridges_samples_model_header_and_overflow_events() {
        let raw_f: Vec<u8> = [-2.0f32, 0.5, f32::NAN, 2.0].iter().flat_map(|v| v.to_ne_bytes()).collect();
        let (mut enc, mut dec) = (vec![0u8; 16], vec![0u8; 16]);
        assert!(encode_samples(0, &raw_f, &mut enc) && decode_samples(0, &enc, &mut dec));
        let out_f: Vec<f32> = dec.chunks_exact(4).map(|b| f32::from_ne_bytes(b.try_into().unwrap())).collect();
        assert_eq!(out_f, vec![-1.0, 0.5, 0.0, 1.0]);

        let mut req_in = vec![0u8; 36];
        req_in[0..8].copy_from_slice(&42u64.to_le_bytes());
        req_in[8..16].copy_from_slice(&(MAXIMUM_PART_BYTES as i64).to_le_bytes());
        req_in[16..24].copy_from_slice(&1u64.to_le_bytes());
        let (mut req_out, mut packet) = ([0u8; 32], [0u8; REQUEST_PACKET_SIZE]);
        let enc_id = (1u64 << 56) | ((Operation::ModelPart as u64) << 48);
        assert!(encode_request(enc_id, &req_in, &mut req_out));
        assert_eq!(u32::from_le_bytes(req_out[0..4].try_into().unwrap()), 17);
        assert!(decode_request(enc_id | (17 + MAXIMUM_PART_BYTES) as u64, &req_out[4..21], &mut packet));
        assert!(!decode_request(enc_id | (18 + MAXIMUM_PART_BYTES) as u64, &req_out[4..21], &mut packet));

        let mut packed = [1u32.to_le_bytes().as_slice(), &[1], &200u32.to_le_bytes()].concat();
        for i in 0..200u32 {
            let t = format!("w{i}");
            packed.extend_from_slice(&(t.len() as u32).to_le_bytes());
            packed.extend_from_slice(t.as_bytes());
            packed.extend_from_slice(&1.0f32.to_bits().to_le_bytes());
            packed.extend_from_slice(&2.0f32.to_bits().to_le_bytes());
            packed.push(0);
        }
        let (mut wire, mut small) = (vec![0u8; packed.len()], [0u8; 4 * QUAD_SIZE]);
        assert!(encode_events(0, &packed, &mut wire) && decode_events(0, &wire, &mut small));
        let handle = (read_u32(&small, 8) as u64) | ((read_u32(&small, 12) as u64) << 32);
        let mut full = vec![0u8; 201 * QUAD_SIZE];
        assert!(handle != 0 && take_quads(handle, &[], &mut full) && loom_bridge::loom_bridge_free(handle));
    }
}
