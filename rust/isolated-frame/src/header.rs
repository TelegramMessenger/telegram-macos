use crate::{HEADER_BYTES, LENGTH_BYTES, MAGIC, PROGRESS_SCALE, VERSION};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Start = 1,
    Ready,
    Request,
    Reply,
    Failure,
    Cancel,
    Progress,
    Message,
}

impl Kind {
    pub fn new(raw: u8) -> Option<Self> {
        let all = [
            Self::Start,
            Self::Ready,
            Self::Request,
            Self::Reply,
            Self::Failure,
            Self::Cancel,
            Self::Progress,
            Self::Message,
        ];
        all.into_iter().find(|&kind| kind as u8 == raw)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FrameError {
    ShortLength,
    ExcessLength,
    WrongMagic,
    UnknownVersion(u16),
    UnknownKind(u8),
    InvalidHeader,
    UnexpectedFrame,
    Truncated,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Header {
    pub kind: Kind,
    pub generation: u64,
    pub request_id: u64,
    pub operation: u32,
    pub detail: u32,
    pub payload_bytes: usize,
}

impl Header {
    pub fn is_canonical(&self) -> bool {
        let is_addressed = self.request_id != 0 && self.operation != 0;
        let is_unaddressed = self.request_id == 0 && self.operation == 0 && self.detail == 0;
        if self.generation == 0 {
            return false;
        }
        match self.kind {
            Kind::Start | Kind::Ready => is_unaddressed && self.payload_bytes == 0,
            Kind::Request => is_addressed && self.detail != 0,
            Kind::Reply => is_addressed && self.detail == 0,
            Kind::Failure => is_addressed && (1..=5).contains(&self.detail) && self.payload_bytes == 0,
            Kind::Cancel => is_addressed && self.detail == 0 && self.payload_bytes == 0,
            Kind::Progress => is_addressed && self.detail <= PROGRESS_SCALE && self.payload_bytes == 0,
            Kind::Message => is_unaddressed && self.payload_bytes > 0,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Frame<A> {
    pub header: Header,
    pub payload: Vec<u8>,
    pub attachments: Option<A>,
}

impl<A> Frame<A> {
    pub fn new(mut header: Header, payload: Vec<u8>) -> Self {
        header.payload_bytes = payload.len();
        Self { header, payload, attachments: None }
    }

    pub fn encoded(&self) -> Option<Vec<u8>> {
        let head = encoded_head(&self.header, self.payload.len())?;
        let mut bytes = Vec::with_capacity(head.len() + self.payload.len());
        bytes.extend_from_slice(&head);
        bytes.extend_from_slice(&self.payload);
        Some(bytes)
    }
}

pub fn encoded_head(header: &Header, payload_bytes: usize) -> Option<[u8; LENGTH_BYTES + HEADER_BYTES]> {
    let length = u32::try_from(payload_bytes.checked_add(HEADER_BYTES)?).ok()?;
    let mut head = [0; LENGTH_BYTES + HEADER_BYTES];
    head[0..4].copy_from_slice(&length.to_be_bytes());
    head[4..8].copy_from_slice(&MAGIC.to_be_bytes());
    head[8..10].copy_from_slice(&VERSION.to_be_bytes());
    head[10] = header.kind as u8;
    head[12..20].copy_from_slice(&header.generation.to_be_bytes());
    head[20..28].copy_from_slice(&header.request_id.to_be_bytes());
    head[28..32].copy_from_slice(&header.operation.to_be_bytes());
    head[32..36].copy_from_slice(&header.detail.to_be_bytes());
    Some(head)
}

pub fn milliseconds(seconds: f64) -> u32 {
    let up = (seconds * 1000.0).ceil();
    let at_least = if up >= 1.0 { up } else { 1.0 };
    (if 600_000.0 < at_least { 600_000.0 } else { at_least }) as u32
}
