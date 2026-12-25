use mtproto_core::transport::InputBuffer;

use super::wire::Failure;

pub const CREDIT: usize = 4 << 20;
pub const CHUNK: usize = 64 << 10;
pub const HEADER: usize = 8;
pub const LAST_STREAM: u32 = 0x00ff_ffff;
const LONGEST: usize = 1 << 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Kind {
    Open = 0x01,
    Data = 0x02,
    Close = 0x03,
    Window = 0x04,
    Pong = 0x06,
    Hello = 0x10,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Frame {
    Welcome,
    Data(u32, Vec<u8>),
    Window(u32, usize),
    Close(u32),
    Ping(Vec<u8>),
    Pong,
    Bye,
}

#[derive(Debug, PartialEq, Eq)]
pub enum FrameRef<'a> {
    Welcome,
    Data(u32, &'a [u8]),
    Window(u32, usize),
    Close(u32),
    Ping(&'a [u8]),
    Pong,
    Bye,
}

pub fn put(kind: Kind, stream: u32, payload: &[u8], out: &mut Vec<u8>) {
    out.reserve(HEADER + payload.len());
    out.extend_from_slice(&((kind as u32) << 24 | stream).to_be_bytes());
    out.extend_from_slice(&(payload.len() as u32).to_be_bytes());
    out.extend_from_slice(payload);
}

pub fn parse(data: &[u8]) -> Result<Option<(FrameRef<'_>, usize)>, Failure> {
    let Some((&[kind, a, b, c, d, e, f, g], rest)) = data.split_first_chunk::<HEADER>() else { return Ok(None) };
    let (stream, length) = (u32::from_be_bytes([0, a, b, c]), u32::from_be_bytes([d, e, f, g]) as usize);
    if length > LONGEST {
        return Err(Failure::Protocol);
    }
    let Some(payload) = rest.get(..length) else { return Ok(None) };
    let frame = match (kind, stream, payload) {
        (0x11, 0, []) => FrameRef::Welcome,
        (0x02, 1.., [_, ..]) => FrameRef::Data(stream, payload),
        (0x04, 1.., &[a, b, c, d]) if payload != [0; 4] => FrameRef::Window(stream, u32::from_be_bytes([a, b, c, d]) as usize),
        (0x03, 1.., []) => FrameRef::Close(stream),
        (0x05, 0, _) => FrameRef::Ping(payload),
        (0x06, 0, _) => FrameRef::Pong,
        (0x1f, 0, _) => FrameRef::Bye,
        _ => return Err(Failure::Protocol),
    };
    Ok(Some((frame, HEADER + length)))
}

#[cfg_attr(not(test), allow(dead_code))]
pub fn take(input: &mut InputBuffer) -> Result<Option<Frame>, Failure> {
    let Some((frame, used)) = parse(input.as_slice())? else { return Ok(None) };
    let owned = match frame {
        FrameRef::Welcome => Frame::Welcome,
        FrameRef::Data(stream, payload) => Frame::Data(stream, payload.to_vec()),
        FrameRef::Window(stream, credit) => Frame::Window(stream, credit),
        FrameRef::Close(stream) => Frame::Close(stream),
        FrameRef::Ping(payload) => Frame::Ping(payload.to_vec()),
        FrameRef::Pong => Frame::Pong,
        FrameRef::Bye => Frame::Bye,
    };
    input.consume(used);
    Ok(Some(owned))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(bytes: &[u8]) -> Result<Vec<Frame>, Failure> {
        let mut input = InputBuffer::new();
        input.extend(bytes);
        std::iter::from_fn(|| take(&mut input).transpose()).collect()
    }

    #[test]
    fn frames_have_the_layout_of_the_protocol() {
        let mut out = Vec::new();
        put(Kind::Hello, 0, &[1], &mut out);
        put(Kind::Open, 0x01_0203, &[], &mut out);
        assert_eq!(out, [0x10, 0, 0, 0, 0, 0, 0, 1, 1, 0x01, 1, 2, 3, 0, 0, 0, 0]);
    }

    fn frame(kind: u8, stream: u32, payload: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        put(Kind::Open, stream, payload, &mut out);
        out[0] = kind;
        out
    }

    #[test]
    fn a_batch_is_read_whatever_its_pieces() {
        let batch = [
            frame(0x11, 0, &[]), frame(0x02, 7, b"abc"), frame(0x04, 7, &70_000u32.to_be_bytes()), frame(0x05, 0, b"token"), frame(0x06, 0, &[]), frame(0x03, 7, &[]), frame(0x1f, 0, b"why"),
        ].concat();
        let whole = [Frame::Welcome, Frame::Data(7, b"abc".to_vec()), Frame::Window(7, 70_000), Frame::Ping(b"token".to_vec()), Frame::Pong, Frame::Close(7), Frame::Bye];
        assert_eq!(read(&batch).unwrap(), whole);
        let (mut input, mut found) = (InputBuffer::new(), Vec::new());
        for byte in batch {
            input.extend(&[byte]);
            found.extend(take(&mut input).unwrap());
        }
        assert_eq!(found, whole);
    }

    #[test]
    fn frames_a_relay_may_not_send_are_refused() {
        let cases: [(u8, u32, &[u8]); 11] = [
            (0x01, 1, &[]), (0x10, 0, &[1]), (0x02, 0, b"x"), (0x02, 1, &[]), (0x03, 0, &[]), (0x03, 1, b"x"), (0x04, 1, &[0; 4]), (0x04, 1, &[1; 3]), (0x04, 0, &[1; 4]), (0x11, 1, &[]), (0x7f, 0, &[]),
        ];
        for (kind, stream, payload) in cases {
            assert_eq!(read(&frame(kind, stream, payload)), Err(Failure::Protocol), "{kind:#x} on {stream}");
        }
        assert_eq!(read(&[0x02, 0, 0, 1, 0, 0x10, 0, 1]), Err(Failure::Protocol), "longer than a frame may be");
    }
}
