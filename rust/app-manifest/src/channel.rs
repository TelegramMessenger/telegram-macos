use crate::wire::{Frame, Message, Reader, encode_fields};

pub const MAX_QUEUED_BYTES: usize = 24 << 20;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChannelEnd {
    Closed,
    Malformed,
    Overloaded,
}

impl ChannelEnd {
    pub fn from_code(code: u8) -> Option<Self> {
        match code {
            0 => Some(Self::Closed),
            1 => Some(Self::Malformed),
            2 => Some(Self::Overloaded),
            _ => None,
        }
    }

    pub fn code(self) -> u8 {
        match self {
            Self::Closed => 0,
            Self::Malformed => 1,
            Self::Overloaded => 2,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ChannelFinish {
    pub reason: ChannelEnd,
    pub close_read_descriptor: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub enum SendAction {
    Send(Vec<u8>),
    InvalidFrame,
    Closed,
    Overloaded(ChannelFinish),
}

#[derive(Debug)]
pub enum ReceiveAction {
    Frames(Vec<Frame>),
    End(ChannelFinish),
    Ignore,
}

#[derive(Default)]
pub struct Channel {
    started: bool,
    ended: bool,
    queued_bytes: usize,
    reader: Reader,
}

impl Channel {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn is_open(&self) -> bool {
        !self.ended
    }

    pub fn is_started(&self) -> bool {
        self.started
    }

    pub fn queued_bytes(&self) -> usize {
        self.queued_bytes
    }

    pub fn start(&mut self) -> bool {
        if self.ended || self.started {
            return false;
        }
        self.started = true;
        true
    }

    pub fn send(&mut self, message: Message, fields_bytes: &[u8], blob: &[u8]) -> SendAction {
        if self.ended {
            return SendAction::Closed;
        }
        let Ok(encoded) = encode_fields(message, fields_bytes, blob) else {
            return SendAction::InvalidFrame;
        };
        let Some(next) = self.queued_bytes.checked_add(encoded.len()) else {
            return match self.finish(ChannelEnd::Overloaded) {
                Some(done) => SendAction::Overloaded(done),
                None => SendAction::Closed,
            };
        };
        if next > MAX_QUEUED_BYTES {
            return match self.finish(ChannelEnd::Overloaded) {
                Some(done) => SendAction::Overloaded(done),
                None => SendAction::Closed,
            };
        }
        self.queued_bytes = next;
        SendAction::Send(encoded)
    }

    pub fn flushed(&mut self, bytes: usize) {
        self.queued_bytes = self.queued_bytes.saturating_sub(bytes);
    }

    pub fn receive(&mut self, bytes: &[u8]) -> ReceiveAction {
        if self.ended {
            return ReceiveAction::Ignore;
        }
        if bytes.is_empty() {
            return match self.finish(ChannelEnd::Closed) {
                Some(done) => ReceiveAction::End(done),
                None => ReceiveAction::Ignore,
            };
        }
        match self.reader.append(bytes) {
            Ok(frames) => ReceiveAction::Frames(frames),
            Err(_) => match self.finish(ChannelEnd::Malformed) {
                Some(done) => ReceiveAction::End(done),
                None => ReceiveAction::Ignore,
            },
        }
    }

    pub fn finish(&mut self, reason: ChannelEnd) -> Option<ChannelFinish> {
        if self.ended {
            return None;
        }
        self.ended = true;
        self.reader = Reader::default();
        Some(ChannelFinish { reason, close_read_descriptor: !self.started })
    }
}
