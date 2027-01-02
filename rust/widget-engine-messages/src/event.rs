use crate::PAYLOAD;
use telegram_isolated_payload::{Reader, Writer};

#[derive(Debug, PartialEq)]
pub enum Event<'a> {
    TaskStarted,
    TaskCompleted,
    Ops(&'a str, Option<&'a [u8]>),
    BinaryOps(&'a [u8], &'a [u8], Option<&'a [u8]>),
    Listen(&'a str),
    PreventDefault(&'a str),
    Anim(&'a str),
    RequestsFrame,
    Log(&'a str, &'a str),
    Diag(&'a str, &'a str),
    Bridge(&'a str, &'a [u8]),
    CopyText(&'a str),
    Request(i64, &'a str, bool),
    Wallet(i64, &'a [u8]),
    Storage(&'a [u8]),
    ResizeAnchor(&'a str),
    WatchesPublicData(bool),
    Loaded,
    Stats(&'a [u8]),
    Died(&'a str),
}

impl<'a> Event<'a> {
    pub fn decode(kind: u16, body: &'a [u8]) -> Option<Self> {
        let mut r = Reader(body);
        let event = match kind {
            1 => Self::TaskStarted,
            2 => Self::TaskCompleted,
            3 => Self::Ops(r.text(PAYLOAD)?, r.optional(|r| r.bytes(PAYLOAD))?),
            4 => Self::BinaryOps(r.bytes(PAYLOAD)?, r.bytes(PAYLOAD)?, r.optional(|r| r.bytes(PAYLOAD))?),
            5 => Self::Listen(r.text(PAYLOAD)?),
            6 => Self::PreventDefault(r.text(PAYLOAD)?),
            7 => Self::Anim(r.text(PAYLOAD)?),
            8 => Self::RequestsFrame,
            9 => Self::Log(r.text(PAYLOAD)?, r.text(PAYLOAD)?),
            10 => Self::Diag(r.text(PAYLOAD)?, r.text(PAYLOAD)?),
            11 => Self::Bridge(r.text(PAYLOAD)?, r.bytes(PAYLOAD)?),
            12 => Self::CopyText(r.text(PAYLOAD)?),
            13 => Self::Request(r.integer()?, r.text(PAYLOAD)?, r.flag()?),
            14 => Self::Wallet(r.integer()?, r.bytes(PAYLOAD)?),
            15 => Self::Storage(r.bytes(PAYLOAD)?),
            16 => Self::ResizeAnchor(r.text(PAYLOAD)?),
            17 => Self::WatchesPublicData(r.flag()?),
            18 => Self::Loaded,
            19 => Self::Stats(r.bytes(PAYLOAD)?),
            20 => Self::Died(r.text(PAYLOAD)?),
            _ => return None,
        };
        let together = match event {
            Self::Ops(json, canvas) => json.len() + canvas.map_or(0, <[u8]>::len),
            Self::BinaryOps(words, strings, canvas) => words.len() + strings.len() + canvas.map_or(0, <[u8]>::len),
            _ => 0,
        };
        if together > PAYLOAD {
            return None;
        }
        r.end(event)
    }

    pub fn encode(&self) -> Option<(u16, Vec<u8>)> {
        let mut w = Writer::default();
        let kind = match *self {
            Self::TaskStarted => 1,
            Self::TaskCompleted => 2,
            Self::Ops(json, canvas) => {
                w.text(json)?;
                w.optional(canvas, Writer::bytes)?;
                3
            }
            Self::BinaryOps(words, strings, canvas) => {
                w.bytes(words)?;
                w.bytes(strings)?;
                w.optional(canvas, Writer::bytes)?;
                4
            }
            Self::Listen(s) => {
                w.text(s)?;
                5
            }
            Self::PreventDefault(s) => {
                w.text(s)?;
                6
            }
            Self::Anim(s) => {
                w.text(s)?;
                7
            }
            Self::RequestsFrame => 8,
            Self::Log(level, text) => {
                w.text(level)?;
                w.text(text)?;
                9
            }
            Self::Diag(kind, detail) => {
                w.text(kind)?;
                w.text(detail)?;
                10
            }
            Self::Bridge(method, args) => {
                w.text(method)?;
                w.bytes(args)?;
                11
            }
            Self::CopyText(s) => {
                w.text(s)?;
                12
            }
            Self::Request(id, data, wallet) => {
                w.integer(id);
                w.text(data)?;
                w.flag(wallet);
                13
            }
            Self::Wallet(id, data) => {
                w.integer(id);
                w.bytes(data)?;
                14
            }
            Self::Storage(data) => {
                w.bytes(data)?;
                15
            }
            Self::ResizeAnchor(s) => {
                w.text(s)?;
                16
            }
            Self::WatchesPublicData(on) => {
                w.flag(on);
                17
            }
            Self::Loaded => 18,
            Self::Stats(data) => {
                w.bytes(data)?;
                19
            }
            Self::Died(s) => {
                w.text(s)?;
                20
            }
        };
        Some((kind, w.0))
    }
}

#[derive(Clone, Copy, Debug)]
pub enum ReplyKind {
    Flag,
    Text,
    Answer,
}

#[derive(Debug, PartialEq)]
pub enum Reply<'a> {
    Flag(bool),
    Text(Option<&'a str>),
    Answer(&'a str, Option<&'a [u8]>),
}

impl<'a> Reply<'a> {
    pub fn decode(kind: ReplyKind, body: &'a [u8]) -> Option<Self> {
        let mut r = Reader(body);
        let value = match kind {
            ReplyKind::Flag => Self::Flag(r.flag()?),
            ReplyKind::Text => Self::Text(r.optional(|r| r.text(PAYLOAD))?),
            ReplyKind::Answer => Self::Answer(r.text(PAYLOAD)?, r.optional(|r| r.bytes(PAYLOAD))?),
        };
        r.end(value)
    }

    pub fn encode(&self) -> Option<Vec<u8>> {
        let mut w = Writer::default();
        match *self {
            Self::Flag(flag) => w.flag(flag),
            Self::Text(s) => w.optional(s, Writer::text)?,
            Self::Answer(json, binary) => {
                w.text(json)?;
                w.optional(binary, Writer::bytes)?;
            }
        }
        Some(w.0)
    }
}
