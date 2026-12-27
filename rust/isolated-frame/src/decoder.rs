use crate::header::{Frame, FrameError, Header, Kind};
use crate::{HEADER_BYTES, LENGTH_BYTES, MAGIC, MAXIMUM_PAYLOAD_BYTES, VERSION};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal<E> {
    Frame(FrameError),
    NotAdmitted(E),
}

impl<E> From<FrameError> for Refusal<E> {
    fn from(error: FrameError) -> Self {
        Self::Frame(error)
    }
}

#[derive(Debug)]
pub struct Decoder<A> {
    buffer: Vec<u8>,
    position: usize,
    arriving: Option<(Header, Vec<u8>)>,
    attachments: Option<A>,
    is_mixed: bool,
}

impl<A> Default for Decoder<A> {
    fn default() -> Self {
        Self { buffer: Vec::new(), position: 0, arriving: None, attachments: None, is_mixed: false }
    }
}

impl<A> Decoder<A> {
    pub fn new() -> Self {
        Self::default()
    }

    fn available(&self) -> usize {
        self.buffer.len() - self.position
    }

    pub fn append_message(&mut self, bytes: Vec<u8>, attachments: Option<A>) {
        self.is_mixed |=
            self.attachments.is_some() || (attachments.is_some() && (self.available() > 0 || self.arriving.is_some()));
        self.attachments = attachments;
        self.append(bytes);
    }

    pub fn append(&mut self, mut bytes: Vec<u8>) {
        if let Some((header, payload)) = &mut self.arriving {
            let taken = (header.payload_bytes - payload.len()).min(bytes.len());
            if taken > 0 {
                if payload.is_empty() && bytes.len() == header.payload_bytes && bytes.capacity() == bytes.len() {
                    *payload = bytes;
                    return;
                }
                payload.reserve_exact(header.payload_bytes - payload.len());
                payload.extend_from_slice(&bytes[..taken]);
                if taken == bytes.len() {
                    return;
                }
                bytes.drain(..taken);
            }
        }
        if self.available() == 0 {
            self.buffer = bytes;
            self.position = 0;
        } else {
            self.buffer.extend_from_slice(&bytes);
        }
    }

    pub fn next_frame<E>(
        &mut self,
        admit: impl FnOnce(&Header) -> Result<(), E>,
    ) -> Result<Option<Frame<A>>, Refusal<E>> {
        if self.is_mixed {
            return Err(FrameError::UnexpectedFrame.into());
        }
        if self.attachments.is_none() {
            return self.plain_frame(admit);
        }
        let mut frame = self.plain_frame(admit)?.ok_or(FrameError::Truncated)?;
        let carries = matches!(frame.header.kind, Kind::Request | Kind::Reply | Kind::Message);
        if self.available() != 0 || !carries {
            return Err(FrameError::UnexpectedFrame.into());
        }
        frame.attachments = self.attachments.take();
        Ok(Some(frame))
    }

    pub fn finish(&self) -> Result<(), FrameError> {
        if self.available() > 0 || self.arriving.is_some() { Err(FrameError::Truncated) } else { Ok(()) }
    }

    fn plain_frame<E>(&mut self, admit: impl FnOnce(&Header) -> Result<(), E>) -> Result<Option<Frame<A>>, Refusal<E>> {
        if let Some((header, payload)) = self.arriving.take() {
            if payload.len() != header.payload_bytes {
                self.arriving = Some((header, payload));
                return Ok(None);
            }
            return Ok(Some(Frame::new(header, payload)));
        }
        let Some(length) = self.buffer[self.position..].first_chunk() else { return Ok(None) };
        let length = u32::from_be_bytes(*length) as usize;
        if length < HEADER_BYTES {
            return Err(FrameError::ShortLength.into());
        }
        if length > HEADER_BYTES + MAXIMUM_PAYLOAD_BYTES {
            return Err(FrameError::ExcessLength.into());
        }
        if self.available() < LENGTH_BYTES + HEADER_BYTES {
            return Ok(None);
        }
        let header = self.header(length - HEADER_BYTES)?;
        admit(&header).map_err(Refusal::NotAdmitted)?;
        let start = self.position + LENGTH_BYTES + HEADER_BYTES;
        if self.position == 0
            && header.payload_bytes != 0
            && start + header.payload_bytes == self.buffer.len()
            && self.buffer.capacity() == self.buffer.len()
        {
            let mut payload = std::mem::take(&mut self.buffer);
            payload.drain(..start);
            return Ok(Some(Frame::new(header, payload)));
        }
        self.position = (start + header.payload_bytes).min(self.buffer.len());
        let is_whole = self.position - start == header.payload_bytes;
        let mut payload = Vec::with_capacity(if start == self.position { 0 } else { header.payload_bytes });
        payload.extend_from_slice(&self.buffer[start..self.position]);
        if self.available() == 0 {
            self.buffer = Vec::new();
            self.position = 0;
        } else if self.position > self.buffer.len() / 2 {
            self.buffer = self.buffer.split_off(self.position);
            self.position = 0;
        }
        if is_whole {
            return Ok(Some(Frame::new(header, payload)));
        }
        self.arriving = Some((header, payload));
        Ok(None)
    }

    fn header(&self, payload_bytes: usize) -> Result<Header, FrameError> {
        let bytes = &self.buffer[self.position..][..LENGTH_BYTES + HEADER_BYTES];
        let word = |at: usize| u32::from_be_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]]);
        let long = |at: usize| u64::from(word(at)) << 32 | u64::from(word(at + 4));
        if word(4) != MAGIC {
            return Err(FrameError::WrongMagic);
        }
        let version = u16::from_be_bytes([bytes[8], bytes[9]]);
        if version != VERSION {
            return Err(FrameError::UnknownVersion(version));
        }
        let kind = Kind::new(bytes[10]).ok_or(FrameError::UnknownKind(bytes[10]))?;
        let header = Header {
            kind,
            generation: long(12),
            request_id: long(20),
            operation: word(28),
            detail: word(32),
            payload_bytes,
        };
        if bytes[11] != 0 || !header.is_canonical() {
            return Err(FrameError::InvalidHeader);
        }
        Ok(header)
    }
}
