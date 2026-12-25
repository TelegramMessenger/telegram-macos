use mtproto_core::transport::{HttpResponseReader, InputBuffer, MAX_HEAD_LEN, accept_for};

use super::wire::Failure;

const LONGEST: usize = 2 << 20;
const LONGEST_CONTROL: usize = 125;

pub fn request(method: &str, host: &str, path: &str, fields: &[(&str, &str)], body: Option<&[u8]>) -> Vec<u8> {
    request_parts(method, host, "", path, None, fields, body)
}

pub fn request_parts(method: &str, host: &str, base: &str, path: &str, origin: Option<&str>, fields: &[(&str, &str)], body: Option<&[u8]>) -> Vec<u8> {
    use std::io::Write;
    let body_len = body.map_or(0, <[u8]>::len);
    let origin_len = origin.map_or(0, |value| value.len() + 10);
    let fields_len: usize = fields.iter().map(|(name, value)| name.len() + value.len() + 4).sum();
    let capacity = method.len() + base.len() + path.len() + host.len() + origin_len + fields_len + body_len + 48;
    let mut out = Vec::with_capacity(capacity);
    out.extend_from_slice(method.as_bytes());
    out.push(b' ');
    out.extend_from_slice(base.as_bytes());
    out.extend_from_slice(path.as_bytes());
    out.extend_from_slice(b" HTTP/1.1\r\nHost: ");
    out.extend_from_slice(host.as_bytes());
    out.extend_from_slice(b"\r\n");
    if let Some(origin) = origin {
        out.extend_from_slice(b"Origin: ");
        out.extend_from_slice(origin.as_bytes());
        out.extend_from_slice(b"\r\n");
    }
    for (name, value) in fields {
        out.extend_from_slice(name.as_bytes());
        out.extend_from_slice(b": ");
        out.extend_from_slice(value.as_bytes());
        out.extend_from_slice(b"\r\n");
    }
    if let Some(body) = body {
        let _ = write!(&mut out, "Content-Length: {}\r\n\r\n", body.len());
        out.extend_from_slice(body);
    } else {
        out.extend_from_slice(b"\r\n");
    }
    out
}

#[derive(Debug)]
pub struct Head {
    pub status: u16,
    lines: String,
}

impl Head {
    fn take(input: &InputBuffer, scanned: &mut usize) -> Result<Option<(Self, usize)>, Failure> {
        let data = input.as_slice();
        let limit = data.len().min(MAX_HEAD_LEN);
        let start = (*scanned).min(limit).saturating_sub(3);
        let found = data[start..limit].windows(4).position(|window| window == b"\r\n\r\n").map(|offset| start + offset);
        let Some(end) = found else {
            *scanned = limit;
            return if data.len() >= MAX_HEAD_LEN { Err(Failure::Protocol) } else { Ok(None) };
        };
        *scanned = 0;
        let text = String::from_utf8_lossy(&data[..end]);
        let (first, lines) = text.split_once("\r\n").unwrap_or((&text, ""));
        let status = first.strip_prefix("HTTP/1.").and_then(|rest| rest.get(2..5)).and_then(|code| code.parse().ok()).ok_or(Failure::Protocol)?;
        Ok(Some((Self { status, lines: lines.to_owned() }, end + 4)))
    }

    pub fn field(&self, name: &str) -> Option<&str> {
        self.lines.split("\r\n").filter_map(|line| line.split_once(':')).find(|(key, _)| key.eq_ignore_ascii_case(name)).map(|(_, value)| value.trim())
    }
}

#[derive(Debug)]
pub struct Answer {
    pub head: Head,
    pub body: Vec<u8>,
    pub keeps: bool,
}

pub struct Exchange {
    input: InputBuffer,
    reader: HttpResponseReader,
    head: Option<Head>,
    scanned: usize,
}

impl Exchange {
    pub fn new() -> Self {
        Self { input: InputBuffer::new(), reader: HttpResponseReader::with_max_body(LONGEST), head: None, scanned: 0 }
    }

    pub fn feed(&mut self, bytes: &[u8]) -> Result<Option<Answer>, Failure> {
        self.input.extend(bytes);
        while self.head.is_none() {
            match Head::take(&self.input, &mut self.scanned)? {
                None => return Ok(None),
                Some((head, length)) if head.status < 200 => self.input.consume(length),
                Some((head, _)) => self.head = Some(head),
            }
        }
        let read = self.reader.read(&mut self.input);
        self.finish(read)
    }

    pub fn end(&mut self) -> Result<Option<Answer>, Failure> {
        let read = self.reader.finish();
        self.finish(read)
    }

    fn finish(&mut self, read: Result<Option<mtproto_core::transport::HttpResponse>, mtproto_core::transport::HttpError>) -> Result<Option<Answer>, Failure> {
        let Some(answer) = read.map_err(|_| Failure::Protocol)? else { return Ok(None) };
        let head = self.head.take().ok_or(Failure::Protocol)?;
        Ok(Some(Answer { head, body: answer.body, keeps: answer.keep_alive && self.input.is_empty() }))
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Message {
    Open,
    Data(Vec<u8>),
    Ping(Vec<u8>),
    Pong,
}

#[derive(Debug, PartialEq, Eq)]
pub enum MessageRef<'a> {
    Open,
    Data(&'a [u8]),
    Ping(&'a [u8]),
    Pong,
}

pub const BINARY: u8 = 0x2;
pub const PING: u8 = 0x9;
pub const PONG: u8 = 0xa;

pub fn mask(opcode: u8, payload: &[u8], key: [u8; 4], out: &mut Vec<u8>) {
    let header_extra = match payload.len() {
        ..126 => 0,
        ..=0xffff => 2,
        _ => 8,
    };
    out.reserve(6 + header_extra + payload.len());
    out.push(0x80 | opcode);
    match payload.len() {
        length @ ..126 => out.push(0x80 | length as u8),
        length @ ..=0xffff => {
            out.push(0x80 | 126);
            out.extend_from_slice(&(length as u16).to_be_bytes());
        }
        length => {
            out.push(0x80 | 127);
            out.extend_from_slice(&(length as u64).to_be_bytes());
        }
    }
    out.extend_from_slice(&key);
    let mask64 = u64::from_ne_bytes([key[0], key[1], key[2], key[3], key[0], key[1], key[2], key[3]]);
    let start = out.len();
    out.resize(start + payload.len(), 0);
    let dst = &mut out[start..];
    let mut src_chunks = payload.chunks_exact(32);
    let mut dst_chunks = dst.chunks_exact_mut(32);
    for (src, dst) in (&mut src_chunks).zip(&mut dst_chunks) {
        for lane in 0..4 {
            let off = lane * 8;
            let word = u64::from_ne_bytes(src[off..off + 8].try_into().unwrap()) ^ mask64;
            dst[off..off + 8].copy_from_slice(&word.to_ne_bytes());
        }
    }
    let mut src_rem8 = src_chunks.remainder().chunks_exact(8);
    let mut dst_rem8 = dst_chunks.into_remainder().chunks_exact_mut(8);
    for (src, dst) in (&mut src_rem8).zip(&mut dst_rem8) {
        let word = u64::from_ne_bytes(src.try_into().unwrap()) ^ mask64;
        dst.copy_from_slice(&word.to_ne_bytes());
    }
    for (index, (dst_byte, src_byte)) in dst_rem8.into_remainder().iter_mut().zip(src_rem8.remainder()).enumerate() {
        *dst_byte = src_byte ^ key[index & 3];
    }
}

pub struct Socket {
    accept: String,
    protocol: String,
    input: InputBuffer,
    open: bool,
    scanned: usize,
}

impl Socket {
    pub fn new(key: &str, protocol: &str) -> Self {
        Self { accept: accept_for(key), protocol: protocol.to_owned(), input: InputBuffer::new(), open: false, scanned: 0 }
    }

    pub fn feed(&mut self, bytes: &[u8], messages: &mut Vec<Message>) -> Result<(), Failure> {
        self.feed_with(bytes, |message| {
            messages.push(match message {
                MessageRef::Open => Message::Open,
                MessageRef::Data(payload) => Message::Data(payload.to_vec()),
                MessageRef::Ping(payload) => Message::Ping(payload.to_vec()),
                MessageRef::Pong => Message::Pong,
            });
        })
    }

    pub fn feed_with(&mut self, bytes: &[u8], mut on_message: impl FnMut(MessageRef<'_>)) -> Result<(), Failure> {
        self.input.extend(bytes);
        if !self.open {
            let Some((head, length)) = Head::take(&self.input, &mut self.scanned)? else { return Ok(()) };
            if head.status != 101 || head.field("Sec-WebSocket-Accept") != Some(&self.accept) || head.field("Sec-WebSocket-Protocol") != Some(&self.protocol) {
                return Err(Failure::Protocol);
            }
            self.input.consume(length);
            self.open = true;
            on_message(MessageRef::Open);
        }
        let mut consumed = 0usize;
        let result = {
            let buffer = self.input.as_slice();
            loop {
                let data = &buffer[consumed..];
                let (first, length, start) = match *data {
                    [first, 126, a, b, ..] => (first, usize::from(u16::from_be_bytes([a, b])), 4),
                    [first, 127, a, b, c, d, e, f, g, h, ..] => (first, usize::try_from(u64::from_be_bytes([a, b, c, d, e, f, g, h])).unwrap_or(usize::MAX), 10),
                    [first, length @ ..126, ..] => (first, usize::from(length), 2),
                    [_, 128..=255, ..] => break Err(Failure::Protocol),
                    _ => break Ok(()),
                };
                let is_control = first & 0x08 != 0;
                if length > if is_control { LONGEST_CONTROL } else { LONGEST } || first & 0x70 != 0 {
                    break Err(Failure::Protocol);
                }
                let Some(payload) = data.get(start..start + length) else { break Ok(()) };
                consumed += start + length;
                match first & 0x0f {
                    0x0 | BINARY => on_message(MessageRef::Data(payload)),
                    PING => on_message(MessageRef::Ping(payload)),
                    PONG => on_message(MessageRef::Pong),
                    0x8 => break Err(Failure::Lost),
                    _ => break Err(Failure::Protocol),
                }
            }
        };
        if consumed > 0 {
            self.input.consume(consumed);
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_answer_keeps_its_fields_whatever_the_pieces() {
        let text = b"HTTP/1.1 103 Early Hints\r\nX-Down-Cursor: 1\r\n\r\nHTTP/1.1 200 OK\r\nx-down-cursor:  7 \r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n\r\n";
        for size in [1, 5, text.len()] {
            let mut exchange = Exchange::new();
            let answers: Vec<Answer> = text.chunks(size).filter_map(|piece| exchange.feed(piece).unwrap()).collect();
            let [answer] = &answers[..] else { panic!("{answers:?}") };
            assert_eq!((answer.head.status, answer.head.field("X-Down-Cursor"), answer.head.field("X-Up-Ack")), (200, Some("7"), None));
            assert_eq!((&answer.body[..], answer.keeps), (&b"abc"[..], true));
        }
    }

    #[test]
    fn an_answer_can_end_with_the_connection() {
        let mut exchange = Exchange::new();
        assert!(exchange.feed(b"HTTP/1.0 200 OK\r\n\r\npage").unwrap().is_none());
        let answer = exchange.end().unwrap().unwrap();
        assert_eq!((&answer.body[..], answer.keeps), (&b"page"[..], false));
        let mut cut = Exchange::new();
        assert!(cut.feed(b"HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\npage").unwrap().is_none());
        assert!(cut.end().is_err());
    }

    #[test]
    fn answers_that_are_no_http_or_too_long_are_refused() {
        for text in [&b"SSH-2.0-OpenSSH_9.6\r\n\r\n"[..], b"HTTP/1.1 abc\r\n\r\n", b"HTTP/1.1 200 OK\r\nContent-Length: 99999999\r\n\r\n"] {
            assert_eq!(Exchange::new().feed(text).unwrap_err(), Failure::Protocol);
        }
        assert_eq!(Exchange::new().feed(&vec![b'a'; MAX_HEAD_LEN + 1]).unwrap_err(), Failure::Protocol);
    }

    const KEY: &str = "dGhlIHNhbXBsZSBub25jZQ==";

    fn upgrade(accept: &str, protocol: &str) -> Result<Vec<Message>, Failure> {
        let text = format!("HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: {accept}\r\nSec-WebSocket-Protocol: {protocol}\r\n\r\n");
        feed(&mut Socket::new(KEY, "tproxy-v1.token"), text.as_bytes())
    }

    fn feed(socket: &mut Socket, bytes: &[u8]) -> Result<Vec<Message>, Failure> {
        let mut messages = Vec::new();
        socket.feed(bytes, &mut messages).map(|()| messages)
    }

    #[test]
    fn an_upgrade_must_prove_the_key_and_echo_the_protocol() {
        assert_eq!(upgrade("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", "tproxy-v1.token"), Ok(vec![Message::Open]));
        assert_eq!(upgrade("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", "tproxy-v1.other"), Err(Failure::Protocol));
        assert_eq!(upgrade("AAAA", "tproxy-v1.token"), Err(Failure::Protocol));
        assert_eq!(feed(&mut Socket::new(KEY, "a"), b"HTTP/1.1 404 Not Found\r\n\r\n"), Err(Failure::Protocol));
    }

    fn frame(first: u8, payload: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        mask(first & 0x0f, payload, [0; 4], &mut out);
        out[0] = first;
        out[1] &= 0x7f;
        let mask = match out[1] {
            127 => 10,
            126 => 4,
            _ => 2,
        };
        out.drain(mask..mask + 4);
        out
    }

    fn read(bytes: &[u8]) -> Result<Vec<Message>, Failure> {
        let mut socket = Socket { open: true, ..Socket::new(KEY, "a") };
        bytes.chunks(3).map(|piece| feed(&mut socket, piece)).collect::<Result<Vec<_>, _>>().map(|found| found.into_iter().flatten().collect())
    }

    #[test]
    fn messages_before_the_end_of_a_socket_are_kept() {
        let (mut socket, mut messages) = (Socket { open: true, ..Socket::new(KEY, "a") }, Vec::new());
        assert_eq!(socket.feed(&[frame(0x82, b"last words"), frame(0x88, &[])].concat(), &mut messages), Err(Failure::Lost));
        assert_eq!(messages, [Message::Data(b"last words".to_vec())]);
    }

    #[test]
    fn messages_of_every_length_are_read() {
        let (short, middle, long) = (vec![1u8; 5], vec![2u8; 300], vec![3u8; 70_000]);
        let bytes = [frame(0x82, &short), frame(0x89, b"are you there"), frame(0x02, &middle), frame(0x80, &long), frame(0x8a, &[])].concat();
        assert_eq!(read(&bytes).unwrap(), [Message::Data(short), Message::Ping(b"are you there".to_vec()), Message::Data(middle), Message::Data(long), Message::Pong]);
    }

    #[test]
    fn frames_a_server_may_not_send_end_the_socket() {
        let mut masked = Vec::new();
        mask(BINARY, b"x", [1; 4], &mut masked);
        for (bytes, failure) in [(frame(0x88, &[]), Failure::Lost), (frame(0x81, b"text"), Failure::Protocol), (frame(0xc2, b"x"), Failure::Protocol), (frame(0x89, &[0; 126]), Failure::Protocol), (masked, Failure::Protocol)] {
            assert_eq!(read(&bytes), Err(failure));
        }
        assert_eq!(read(&[0x82, 127, 0, 0, 0, 0, 1, 0, 0, 0]), Err(Failure::Protocol));
    }

    #[test]
    fn client_frames_are_masked() {
        let mut out = Vec::new();
        mask(PONG, b"abcde", [1, 2, 3, 4], &mut out);
        assert_eq!(out, [0x8a, 0x85, 1, 2, 3, 4, b'a' ^ 1, b'b' ^ 2, b'c' ^ 3, b'd' ^ 4, b'e' ^ 1]);
    }

    fn mask_reference(opcode: u8, payload: &[u8], key: [u8; 4], out: &mut Vec<u8>) {
        out.push(0x80 | opcode);
        match payload.len() {
            length @ ..126 => out.push(0x80 | length as u8),
            length @ ..=0xffff => {
                out.push(0x80 | 126);
                out.extend_from_slice(&(length as u16).to_be_bytes());
            }
            length => {
                out.push(0x80 | 127);
                out.extend_from_slice(&(length as u64).to_be_bytes());
            }
        }
        out.extend_from_slice(&key);
        out.extend(payload.iter().zip(key.iter().cycle()).map(|(byte, key)| byte ^ key));
    }

    fn request_reference(method: &str, host: &str, path: &str, fields: &[(&str, &str)], body: Option<&[u8]>) -> Vec<u8> {
        let mut text = format!("{method} {path} HTTP/1.1\r\nHost: {host}\r\n");
        for (name, value) in fields {
            text += &format!("{name}: {value}\r\n");
        }
        if let Some(body) = body {
            text += &format!("Content-Length: {}\r\n", body.len());
        }
        [text.as_bytes(), b"\r\n", body.unwrap_or_default()].concat()
    }

    #[test]
    fn mask_and_request_match_reference() {
        let key = [0x37, 0xfa, 0x21, 0x3d];
        for len in (0..=130).chain([255, 256, 4097, 65_535, 65_536, 70_003]) {
            let payload: Vec<u8> = (0..len).map(|i| ((i * 31 + 7) & 0xff) as u8).collect();
            let (mut got, mut want) = (vec![0xaa, 0xbb], vec![0xaa, 0xbb]);
            mask(BINARY, &payload, key, &mut got);
            mask_reference(BINARY, &payload, key, &mut want);
            assert_eq!(got, want, "len={len}");
        }
        let fields = [("Authorization", "Bearer abc"), ("Content-Type", "application/octet-stream"), ("X-Up-Seq", "42")];
        let body = vec![0x11u8; 1024];
        assert_eq!(request("POST", "example.com", "/api/v1/up", &fields, Some(&body)), request_reference("POST", "example.com", "/api/v1/up", &fields, Some(&body)));
        assert_eq!(request("GET", "example.com", "/api/v1/down", &fields, None), request_reference("GET", "example.com", "/api/v1/down", &fields, None));
        let with_origin = [("Origin", "https://example.com"), fields[0], fields[1], fields[2]];
        assert_eq!(
            request_parts("POST", "example.com", "/base/", "api/v1/up", Some("https://example.com"), &fields, Some(&body)),
            request_reference("POST", "example.com", "/base/api/v1/up", &with_origin, Some(&body))
        );
    }

    #[test]
    fn oversized_terminated_header_is_refused() {
        let mut huge = b"HTTP/1.1 200 OK\r\nX-Pad: ".to_vec();
        huge.resize(MAX_HEAD_LEN, b'a');
        huge.extend_from_slice(b"\r\n\r\n");
        assert_eq!(Exchange::new().feed(&huge).unwrap_err(), Failure::Protocol);

        let mut boundary = b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nX-Pad: ".to_vec();
        boundary.resize(MAX_HEAD_LEN - 4, b'b');
        boundary.extend_from_slice(b"\r\n\r\n");
        for chunk in [1, 7, 257, boundary.len()] {
            let mut exchange = Exchange::new();
            let mut answer = None;
            for piece in boundary.chunks(chunk) {
                if let Some(found) = exchange.feed(piece).unwrap() {
                    answer = Some(found);
                }
            }
            assert_eq!(answer.unwrap().head.status, 200);
        }
    }

    #[test]
    fn feed_with_matches_feed_across_chunk_sizes() {
        let upgrade = format!("HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\nSec-WebSocket-Protocol: tproxy-v1.token\r\n\r\n");
        let stream = [upgrade.into_bytes(), frame(0x82, b"hello"), frame(0x89, b"ping"), frame(0x8a, &[]), frame(0x82, &[9u8; 400])].concat();
        for chunk in [1, 3, 19, stream.len()] {
            let (mut a, mut b) = (Socket::new(KEY, "tproxy-v1.token"), Socket::new(KEY, "tproxy-v1.token"));
            let (mut want, mut got) = (Vec::new(), Vec::new());
            for piece in stream.chunks(chunk) {
                a.feed(piece, &mut want).unwrap();
                b.feed_with(piece, |msg| {
                    got.push(match msg {
                        MessageRef::Open => Message::Open,
                        MessageRef::Data(d) => Message::Data(d.to_vec()),
                        MessageRef::Ping(p) => Message::Ping(p.to_vec()),
                        MessageRef::Pong => Message::Pong,
                    });
                })
                .unwrap();
            }
            assert_eq!(got, want, "chunk={chunk}");
        }
    }
}
