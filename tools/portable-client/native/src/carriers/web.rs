use mtproto_core::transport::{HttpResponseReader, InputBuffer, MAX_HEAD_LEN, accept_for};

use super::wire::Failure;

const LONGEST: usize = 2 << 20;
const LONGEST_CONTROL: usize = 125;

pub fn request(method: &str, host: &str, path: &str, fields: &[(&str, &str)], body: Option<&[u8]>) -> Vec<u8> {
    let mut text = format!("{method} {path} HTTP/1.1\r\nHost: {host}\r\n");
    for (name, value) in fields {
        text += &format!("{name}: {value}\r\n");
    }
    if let Some(body) = body {
        text += &format!("Content-Length: {}\r\n", body.len());
    }
    [text.as_bytes(), b"\r\n", body.unwrap_or_default()].concat()
}

#[derive(Debug)]
pub struct Head {
    pub status: u16,
    lines: String,
}

impl Head {
    fn take(input: &InputBuffer) -> Result<Option<(Self, usize)>, Failure> {
        let data = input.as_slice();
        let Some(end) = data.windows(4).position(|window| window == b"\r\n\r\n") else {
            return if data.len() > MAX_HEAD_LEN { Err(Failure::Protocol) } else { Ok(None) };
        };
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
}

impl Exchange {
    pub fn new() -> Self {
        Self { input: InputBuffer::new(), reader: HttpResponseReader::with_max_body(LONGEST), head: None }
    }

    pub fn feed(&mut self, bytes: &[u8]) -> Result<Option<Answer>, Failure> {
        self.input.extend(bytes);
        while self.head.is_none() {
            match Head::take(&self.input)? {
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

pub const BINARY: u8 = 0x2;
pub const PING: u8 = 0x9;
pub const PONG: u8 = 0xa;

pub fn mask(opcode: u8, payload: &[u8], key: [u8; 4], out: &mut Vec<u8>) {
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

pub struct Socket {
    accept: String,
    protocol: String,
    input: InputBuffer,
    open: bool,
}

impl Socket {
    pub fn new(key: &str, protocol: &str) -> Self {
        Self { accept: accept_for(key), protocol: protocol.to_owned(), input: InputBuffer::new(), open: false }
    }

    pub fn feed(&mut self, bytes: &[u8], messages: &mut Vec<Message>) -> Result<(), Failure> {
        self.input.extend(bytes);
        if !self.open {
            let Some((head, length)) = Head::take(&self.input)? else { return Ok(()) };
            if head.status != 101 || head.field("Sec-WebSocket-Accept") != Some(&self.accept) || head.field("Sec-WebSocket-Protocol") != Some(&self.protocol) {
                return Err(Failure::Protocol);
            }
            self.input.consume(length);
            self.open = true;
            messages.push(Message::Open);
        }
        while let Some(message) = self.next()? {
            messages.push(message);
        }
        Ok(())
    }

    fn next(&mut self) -> Result<Option<Message>, Failure> {
        let data = self.input.as_slice();
        let (first, length, start) = match *data {
            [first, 126, a, b, ..] => (first, usize::from(u16::from_be_bytes([a, b])), 4),
            [first, 127, a, b, c, d, e, f, g, h, ..] => (first, usize::try_from(u64::from_be_bytes([a, b, c, d, e, f, g, h])).unwrap_or(usize::MAX), 10),
            [first, length @ ..126, ..] => (first, usize::from(length), 2),
            [_, 128..=255, ..] => return Err(Failure::Protocol),
            _ => return Ok(None),
        };
        let is_control = first & 0x08 != 0;
        if length > if is_control { LONGEST_CONTROL } else { LONGEST } || first & 0x70 != 0 {
            return Err(Failure::Protocol);
        }
        let Some(payload) = data.get(start..start + length).map(<[u8]>::to_vec) else { return Ok(None) };
        self.input.consume(start + length);
        match first & 0x0f {
            0x0 | BINARY => Ok(Some(Message::Data(payload))),
            PING => Ok(Some(Message::Ping(payload))),
            PONG => Ok(Some(Message::Pong)),
            0x8 => Err(Failure::Lost),
            _ => Err(Failure::Protocol),
        }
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
}
