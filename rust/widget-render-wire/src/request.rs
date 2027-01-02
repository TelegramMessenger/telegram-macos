use crate::InvalidMessage;
use telegram_isolated_payload::{Reader, Writer};

pub const PAYLOAD: usize = 4 << 20;

pub fn valid_payload_length(size: usize) -> bool {
    (1..=PAYLOAD).contains(&size)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum Kind {
    Down = 1,
    Drag,
    Up,
    Move,
    Exit,
    Scroll,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Input {
    pub kind: Kind,
    pub precise: bool,
    pub x: f64,
    pub y: f64,
    pub clicks: i32,
    pub modifiers: u64,
    pub dx: f64,
    pub dy: f64,
    pub phase: u64,
    pub momentum: u64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Request<'a> {
    Decode { payload: &'a [u8], gzip_only: bool },
    Input(Input),
}

impl<'a> Request<'a> {
    fn valid(&self) -> bool {
        match self {
            Self::Decode { payload, .. } => valid_payload_length(payload.len()),
            Self::Input(i) => i.clicks >= 0 && [i.x, i.y, i.dx, i.dy].into_iter().all(f64::is_finite),
        }
    }

    pub fn decode(operation: u16, body: &'a [u8]) -> Result<Self, InvalidMessage> {
        Self::read(operation, body).filter(Self::valid).ok_or(InvalidMessage)
    }

    fn read(operation: u16, body: &'a [u8]) -> Option<Self> {
        let mut r = Reader(body);
        let request = match operation {
            1 if body.len() <= PAYLOAD + 5 => Self::Decode { gzip_only: r.flag()?, payload: r.bytes(PAYLOAD)? },
            4 if body.len() == 62 => Self::Input(Input {
                kind: match r.byte()? {
                    1 => Kind::Down,
                    2 => Kind::Drag,
                    3 => Kind::Up,
                    4 => Kind::Move,
                    5 => Kind::Exit,
                    6 => Kind::Scroll,
                    _ => return None,
                },
                precise: r.flag()?,
                x: r.double()?,
                y: r.double()?,
                clicks: r.i32()?,
                modifiers: u64::from_be_bytes(r.take()?),
                dx: r.double()?,
                dy: r.double()?,
                phase: u64::from_be_bytes(r.take()?),
                momentum: u64::from_be_bytes(r.take()?),
            }),
            _ => return None,
        };
        r.end(request)
    }

    pub fn encode(&self) -> Result<(u16, Vec<u8>), InvalidMessage> {
        if !self.valid() {
            return Err(InvalidMessage);
        }
        match self {
            Self::Decode { payload, gzip_only } => {
                let mut w = Writer(Vec::with_capacity(5 + payload.len()));
                w.flag(*gzip_only);
                w.bytes(payload).ok_or(InvalidMessage)?;
                Ok((1, w.0))
            }
            Self::Input(i) => {
                let mut w = Writer(Vec::with_capacity(62));
                w.0.push(i.kind as u8);
                w.flag(i.precise);
                w.double(i.x);
                w.double(i.y);
                w.i32(i.clicks);
                w.integer(i.modifiers as i64);
                w.double(i.dx);
                w.double(i.dy);
                w.integer(i.phase as i64);
                w.integer(i.momentum as i64);
                Ok((4, w.0))
            }
        }
    }

    pub fn reply<'b>(&self, body: &'b [u8]) -> Result<&'b str, InvalidMessage> {
        if !matches!(self, Self::Decode { .. }) || !self.valid() || body.len() > PAYLOAD + 4 {
            return Err(InvalidMessage);
        }
        let mut r = Reader(body);
        let html = r.text(PAYLOAD).filter(|s| !s.is_empty()).ok_or(InvalidMessage)?;
        r.end(html).ok_or(InvalidMessage)
    }
}

pub fn encode_page(html: &str) -> Result<Vec<u8>, InvalidMessage> {
    if !valid_payload_length(html.len()) {
        return Err(InvalidMessage);
    }
    let mut w = Writer(Vec::with_capacity(4 + html.len()));
    w.text(html).ok_or(InvalidMessage)?;
    Ok(w.0)
}

pub fn encode_decode_header(gzip_only: bool, payload_len: usize) -> Result<[u8; 5], InvalidMessage> {
    if !valid_payload_length(payload_len) {
        return Err(InvalidMessage);
    }
    let len = (payload_len as u32).to_be_bytes();
    Ok([u8::from(gzip_only), len[0], len[1], len[2], len[3]])
}

pub fn encode_page_header(page_len: usize) -> Result<[u8; 4], InvalidMessage> {
    if !valid_payload_length(page_len) {
        return Err(InvalidMessage);
    }
    Ok((page_len as u32).to_be_bytes())
}

pub fn valid_page_reply_header(body_len: usize, head: [u8; 4]) -> bool {
    let len = u32::from_be_bytes(head) as usize;
    valid_payload_length(len) && body_len == 4usize.checked_add(len).unwrap_or(usize::MAX)
}
