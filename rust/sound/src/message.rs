use crate::{Encoder, FRAME, Gather, LARGEST_PACKET, Pages, RATE};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum State {
    Open,
    Finished,
    Failed,
}

#[derive(Clone, Debug)]
struct Track {
    pages: Pages,
    packet: [u8; LARGEST_PACKET],
    size: Option<usize>,
    encoded: i64,
}

impl Track {
    fn encode(&mut self, frame: &[i16; FRAME], encoder: &mut impl Encoder, output: &mut Vec<u8>) -> bool {
        self.submit(self.encoded, false, output);
        self.size = encoder.encode(frame, &mut self.packet).filter(|size| *size <= LARGEST_PACKET);
        self.encoded += FRAME as i64;
        self.size.is_some()
    }

    fn submit(&mut self, position: i64, last: bool, output: &mut Vec<u8>) {
        let Some(size) = self.size.take() else { return };
        self.pages.add(&self.packet[..size], position, last);
        if last || position - self.pages.position() >= RATE as i64 {
            self.write_pages(output);
        }
        while self.pages.is_full() {
            self.pages.next(output);
        }
    }

    fn write_pages(&mut self, output: &mut Vec<u8>) {
        while !self.pages.is_empty() {
            self.pages.next(output);
        }
    }
}

pub(crate) fn append_le(bytes: &mut Vec<u8>, samples: &[i16]) {
    let start = bytes.len();
    bytes.resize(start + samples.len() * 2, 0);
    for (pair, sample) in bytes[start..].as_chunks_mut::<2>().0.iter_mut().zip(samples) {
        *pair = sample.to_le_bytes();
    }
}

#[derive(Clone, Debug)]
pub struct Message {
    track: Track,
    sound: Gather<i16, FRAME>,
    skipped: i64,
    total: i64,
    state: State,
}

impl Message {
    pub fn new(serial: u32, lookahead: u16, version: &str, output: &mut Vec<u8>) -> Self {
        let mut head = *b"OpusHead\x01\x01\0\0\0\0\0\0\0\0\0";
        head[10..12].copy_from_slice(&lookahead.to_le_bytes());
        head[12..16].copy_from_slice(&(RATE as u32).to_le_bytes());
        let mut tags = b"OpusTags".to_vec();
        tags.extend_from_slice(&(version.len() as u32).to_le_bytes());
        tags.extend_from_slice(version.as_bytes());
        tags.extend_from_slice(&[0; 4]);
        tags.resize((tags.len() + 767) / 255 * 255 - 1, 0);
        let mut track = Track { pages: Pages::new(serial), packet: [0; LARGEST_PACKET], size: None, encoded: 0 };
        for packet in [&head[..], &tags] {
            track.pages.add(packet, 0, false);
            track.write_pages(output);
        }
        Self { track, sound: Gather::default(), skipped: i64::from(lookahead), total: 0, state: State::Open }
    }

    pub fn duration(&self) -> f64 {
        self.total as f64 / RATE as f64
    }

    pub fn is_open(&self) -> bool {
        self.state == State::Open
    }

    pub fn is_finished(&self) -> bool {
        self.state == State::Finished
    }

    pub fn is_failed(&self) -> bool {
        self.state == State::Failed
    }

    pub fn take_frames(&mut self, pcm: &[u8], frames: &mut Vec<u8>) -> bool {
        if !self.is_open() || pcm.len() % 2 != 0 {
            return false;
        }
        let pairs = pcm.as_chunks::<2>().0;
        self.total += pairs.len() as i64;
        let samples: Vec<i16> = pairs.iter().map(|&pair| i16::from_le_bytes(pair)).collect();
        let mut rest = samples.as_slice();
        while !rest.is_empty() {
            let (taken, frame) = self.sound.next(rest);
            if let Some(frame) = frame {
                append_le(frames, frame);
            }
            rest = &rest[taken..];
        }
        true
    }

    pub fn push_packet(&mut self, packet: Option<&[u8]>, output: &mut Vec<u8>) -> bool {
        self.track.submit(self.track.encoded, false, output);
        self.track.encoded += FRAME as i64;
        if let Some(bytes) = packet.filter(|bytes| bytes.len() <= LARGEST_PACKET) {
            self.track.packet[..bytes.len()].copy_from_slice(bytes);
            self.track.size = Some(bytes.len());
            true
        } else {
            self.track.size = None;
            self.state = State::Failed;
            false
        }
    }

    pub fn take_finish_frames(&mut self, frames: &mut Vec<u8>) -> Option<bool> {
        if !self.is_open() {
            return (self.state == State::Finished).then_some(true);
        }
        let end = self.total + self.skipped;
        let mut encoded = self.track.encoded;
        while encoded < end {
            append_le(frames, self.sound.padded());
            encoded += FRAME as i64;
        }
        Some(false)
    }

    pub fn complete_finish(&mut self, output: &mut Vec<u8>) -> bool {
        if !self.is_open() {
            return self.state == State::Finished;
        }
        self.track.submit(self.total + self.skipped, true, output);
        self.state = State::Finished;
        true
    }

    pub fn write(&mut self, mut sound: &[i16], encoder: &mut impl Encoder, output: &mut Vec<u8>) -> bool {
        if !self.is_open() {
            return false;
        }
        self.total += sound.len() as i64;
        while !sound.is_empty() {
            let (taken, frame) = self.sound.next(sound);
            if let Some(frame) = frame
                && !self.track.encode(frame, encoder, output)
            {
                self.state = State::Failed;
                return false;
            }
            sound = &sound[taken..];
        }
        true
    }

    pub fn flush(&mut self, output: &mut Vec<u8>) {
        self.track.submit(self.track.encoded, false, output);
        self.track.write_pages(output);
    }

    pub fn finish(&mut self, encoder: &mut impl Encoder, output: &mut Vec<u8>) -> bool {
        if !self.is_open() {
            return self.state == State::Finished;
        }
        let end = self.total + self.skipped;
        while self.track.encoded < end {
            if !self.track.encode(self.sound.padded(), encoder, output) {
                self.state = State::Failed;
                return false;
            }
        }
        self.track.submit(end, true, output);
        self.state = State::Finished;
        true
    }
}
