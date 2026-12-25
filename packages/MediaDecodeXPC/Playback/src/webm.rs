use crate::pictures::fit;
use playback_vp9::{Decoder, Picture, PictureRef};
use std::ops::Range;

pub const MAX_FILE: u64 = 4 << 20;
const MAX_EDGE: u64 = 512;
const MAX_PACKET: usize = 1 << 20;
const MAX_PACKETS: usize = 900;
const MAX_PIXELS: u64 = 32 << 20;
const MAX_PAUSE: u64 = 10_000_000;
const MIN_DURATION: u64 = 20_000;

const SEGMENT: u64 = 0x1853_8067;
const INFO: u64 = 0x1549_a966;
const TIMESTAMP_SCALE: u64 = 0x2a_d7b1;
const DURATION: u64 = 0x4489;
const TRACKS: u64 = 0x1654_ae6b;
const TRACK_ENTRY: u64 = 0xae;
const TRACK_NUMBER: u64 = 0xd7;
const CODEC_ID: u64 = 0x86;
const VIDEO: u64 = 0xe0;
const PIXEL_WIDTH: u64 = 0xb0;
const PIXEL_HEIGHT: u64 = 0xba;
const CLUSTER: u64 = 0x1f43_b675;
const TIMESTAMP: u64 = 0xe7;
const SIMPLE_BLOCK: u64 = 0xa3;
const BLOCK_GROUP: u64 = 0xa0;
const BLOCK: u64 = 0xa1;
const BLOCK_ADDITIONS: u64 = 0x75a1;
const BLOCK_MORE: u64 = 0xa6;
const BLOCK_ADD_ID: u64 = 0xee;
const BLOCK_ADDITIONAL: u64 = 0xa5;

fn number(data: &mut &[u8], keeps_marker: bool) -> Option<u64> {
    let length = data.first()?.leading_zeros() as usize + 1;
    let (head, rest) = data.split_at_checked(length).filter(|_| length <= 8)?;
    *data = rest;
    let value = unsigned(head);
    Some(if keeps_marker { value } else { value & !(1 << (7 * length)) })
}

fn unsigned(body: &[u8]) -> u64 {
    body.iter().fold(0, |sum, byte| sum << 8 | u64::from(*byte))
}

fn float(body: &[u8]) -> Option<f64> {
    body.try_into().map(f64::from_be_bytes).or_else(|_| body.try_into().map(|bytes| f32::from_be_bytes(bytes).into())).ok()
}

fn element<'a>(data: &mut &'a [u8]) -> Option<(u64, &'a [u8])> {
    let (id, size) = (number(data, true)?, number(data, false)?);
    if id == SEGMENT || id == CLUSTER {
        return Some((id, &[]));
    }
    let (body, rest) = data.split_at_checked(usize::try_from(size).ok()?)?;
    *data = rest;
    Some((id, body))
}

fn child(mut body: &[u8], wanted: u64) -> Option<&[u8]> {
    loop {
        let (id, part) = element(&mut body)?;
        if id == wanted {
            return Some(part);
        }
    }
}

struct Track {
    number: u64,
    size: (u32, u32),
}

impl Track {
    fn find(mut tracks: &[u8]) -> Option<Self> {
        loop {
            let (id, entry) = element(&mut tracks)?;
            if id != TRACK_ENTRY || child(entry, CODEC_ID)? != b"V_VP9" {
                continue;
            }
            let video = child(entry, VIDEO)?;
            let side = |id| child(video, id).map(unsigned).filter(|side| (1..=MAX_EDGE).contains(side));
            return Some(Self {
                number: child(entry, TRACK_NUMBER).map(unsigned)?,
                size: (side(PIXEL_WIDTH)? as u32, side(PIXEL_HEIGHT)? as u32),
            });
        }
    }
}

fn alpha(mut additions: &[u8]) -> Option<&[u8]> {
    loop {
        let (id, more) = element(&mut additions)?;
        if id == BLOCK_MORE && child(more, BLOCK_ADD_ID).is_none_or(|id| unsigned(id) == 1) {
            return child(more, BLOCK_ADDITIONAL);
        }
    }
}

fn index(packet: &[u8]) -> Option<(usize, usize, usize)> {
    let last = *packet.last()?;
    let (width, count) = (usize::from(last >> 3 & 3) + 1, usize::from(last & 7) + 1);
    let end = packet.len().checked_sub(2 + width * count)?;
    (last & 0xe0 == 0xc0 && packet[end] == last).then_some((end, width, count))
}

fn length(bytes: &[u8]) -> usize {
    bytes.iter().rfold(0, |sum, byte| sum << 8 | usize::from(*byte))
}

struct Bits<'a>(&'a [u8], usize);

impl Bits<'_> {
    fn read(&mut self, count: usize) -> Option<u64> {
        (0..count).try_fold(0, |sum, _| {
            let bit = self.0.get(self.1 / 8)? >> (7 - self.1 % 8) & 1;
            self.1 += 1;
            Some(sum << 1 | u64::from(bit))
        })
    }
}

fn is_repeat(frame: &[u8]) -> bool {
    frame.first().is_some_and(|first| first >> 3 == 0b10001)
}

const SYNC_CODE: u64 = 0x49_83_42;
const RGB: u64 = 7;

fn declared_pixels(frame: &[u8]) -> Option<u64> {
    if is_repeat(frame) {
        return Some(0);
    }
    let mut bits = Bits(frame, 0);
    if bits.read(5)? != 0b10000 {
        return None;
    }
    let (is_inter, is_shown, is_resilient) = (bits.read(1)? == 1, bits.read(1)? == 1, bits.read(1)? == 1);
    if !is_inter {
        if bits.read(24)? != SYNC_CODE || bits.read(3)? == RGB {
            return None;
        }
        bits.read(1)?;
    } else {
        let is_intra_only = !is_shown && bits.read(1)? == 1;
        bits.read(if is_resilient { 0 } else { 2 })?;
        if is_intra_only {
            if bits.read(24)? != SYNC_CODE {
                return None;
            }
            bits.read(8)?;
        } else {
            bits.read(20)?;
            for _ in 0..3 {
                if bits.read(1)? == 1 {
                    return Some(0);
                }
            }
        }
    }
    let (width, height) = (bits.read(16)? + 1, bits.read(16)? + 1);
    (width.max(height) <= MAX_EDGE).then_some(width * height)
}

struct Budget {
    largest: u64,
    left: u64,
}

struct Arena {
    data: Vec<u8>,
    frames: Vec<Range<usize>>,
}

enum Decoded<'a> {
    Borrowed(PictureRef<'a>),
    Owned(&'a Picture),
}

impl<'a> Decoded<'a> {
    fn as_ref(self) -> PictureRef<'a> {
        match self {
            Self::Borrowed(picture) => picture,
            Self::Owned(picture) => picture.as_ref(),
        }
    }
}

impl Arena {
    fn discard(&self, decoder: &mut Decoder, range: Range<usize>) -> Option<()> {
        for frame in &self.frames[range] {
            decoder.decode_frame_ref(&self.data[frame.clone()]).ok()?;
        }
        Some(())
    }

    fn decode_for_output<'a>(
        &self,
        decoder: &'a mut Decoder,
        range: Range<usize>,
        fallback: &'a mut Picture,
    ) -> Option<Option<Decoded<'a>>> {
        let Some((last, head)) = self.frames[range].split_last() else {
            return Some(None);
        };
        let mut has_fallback = false;
        for frame in head {
            if let Some(shown) = decoder.decode_frame_ref(&self.data[frame.clone()]).ok()? {
                fallback.copy_from(shown);
                has_fallback = true;
            }
        }
        match decoder.decode_frame_ref(&self.data[last.clone()]).ok()? {
            Some(shown) => Some(Some(Decoded::Borrowed(shown))),
            None if has_fallback => Some(Some(Decoded::Owned(fallback))),
            None => Some(None),
        }
    }
}

impl Budget {
    fn frames(&mut self, root: &[u8], packet: &[u8], frames_out: &mut Vec<Range<usize>>) -> Option<Range<usize>> {
        if packet.len() > MAX_PACKET {
            return None;
        }
        let start = frames_out.len();
        let base = root.as_ptr().addr();
        let mut push = |frame: &[u8]| {
            self.largest = self.largest.max(declared_pixels(frame)?);
            self.left = self.left.checked_sub(self.largest)?;
            let slice = if is_repeat(frame) { &frame[..1] } else { frame };
            let offset = slice.as_ptr().addr().checked_sub(base)?;
            let end = offset.checked_add(slice.len())?;
            if end > root.len() {
                return None;
            }
            frames_out.push(offset..end);
            Some(())
        };
        if let Some((end, width, count)) = index(packet) {
            let mut frames = &packet[..end];
            for size in packet[end + 1..][..width * count].chunks_exact(width) {
                let (frame, rest) = frames.split_at_checked(length(size))?;
                if let Some((body, step, nested)) = index(frame)
                    && (nested != 1 || length(&frame[body + 1..][..step]) > body)
                {
                    return None;
                }
                push(frame)?;
                frames = rest;
            }
        } else {
            push(packet)?;
        }
        Some(start..frames_out.len())
    }
}

struct Packet {
    start: u64,
    colour: Range<usize>,
    alpha: Range<usize>,
}

pub struct Webm {
    pub size: (u32, u32),
    pub duration: u64,
    interval: u64,
    packets: Vec<Packet>,
    colour: Decoder,
    alpha: Option<Decoder>,
    colour_frame: Picture,
    alpha_frame: Picture,
    arena: Arena,
    scratch: crate::video::ConvertScratch,
    next: usize,
    shown: Option<u64>,
}

impl Webm {
    pub fn open(data: Vec<u8>, edge: u32, fps: u32) -> Option<Self> {
        let (mut scale, mut ticks, mut time, mut track) = (1_000_000, None, 0, None);
        let (mut colours, mut alphas) = (Budget { largest: 0, left: MAX_PIXELS }, Budget { largest: 0, left: MAX_PIXELS });
        let mut frames = Vec::new();
        let mut packets: Vec<Packet> = Vec::new();
        {
            let root = data.as_slice();
            let mut cursor = root;
            while !cursor.is_empty() {
                let (id, body) = element(&mut cursor)?;
                let (mut block, extra) = match id {
                    INFO => {
                        scale = child(body, TIMESTAMP_SCALE).map_or(scale, unsigned);
                        ticks = child(body, DURATION).and_then(float);
                        continue;
                    }
                    TRACKS => {
                        track = Some(Track::find(body)?);
                        continue;
                    }
                    TIMESTAMP => {
                        time = unsigned(body);
                        continue;
                    }
                    SIMPLE_BLOCK => (body, None),
                    BLOCK_GROUP => (child(body, BLOCK)?, child(body, BLOCK_ADDITIONS).and_then(alpha)),
                    _ => continue,
                };
                let track = track.as_ref()?;
                if number(&mut block, false)? != track.number {
                    continue;
                }
                let ([high, low, flags], picture) = block.split_first_chunk()?;
                let start = time.checked_add_signed(i16::from_be_bytes([*high, *low]).into())?.checked_mul(scale)? / 1000;
                let pause = start.checked_sub(packets.last().map_or(0, |packet| packet.start))?;
                if flags & 6 != 0 || pause > MAX_PAUSE || packets.len() == MAX_PACKETS {
                    return None;
                }
                packets.push(Packet { start, colour: colours.frames(root, picture, &mut frames)?, alpha: extra.map_or(Some(0..0), |extra| alphas.frames(root, extra, &mut frames))? });
            }
        }
        let (track, last) = (track?, packets.last()?.start);
        if packets.iter().any(|packet| packet.alpha.is_empty() != packets[0].alpha.is_empty()) {
            return None;
        }
        let interval = 1_000_000 / u64::from(fps.max(1));
        let step = packets.iter().rev().nth(1).map_or(interval, |packet| last - packet.start);
        let duration = ticks.map(|ticks| (ticks * scale as f64 / 1000.) as u64).filter(|end| *end > last).unwrap_or(last + step).max(MIN_DURATION);
        if duration - last > MAX_PAUSE {
            return None;
        }
        Some(Self {
            size: fit(track.size.0, track.size.1, edge),
            duration,
            interval,
            colour: Decoder::new()?,
            alpha: if packets[0].alpha.is_empty() { None } else { Some(Decoder::new()?) },
            colour_frame: Picture::default(),
            alpha_frame: Picture::default(),
            packets,
            arena: Arena { data, frames },
            scratch: crate::video::ConvertScratch::default(),
            next: 0,
            shown: None,
        })
    }

    pub fn remaining(&self, from: u64) -> usize {
        let rewinding = self.next > 0 && from <= self.packets[self.next - 1].start;
        let start = if rewinding { 0 } else { self.next };
        self.packets.len().saturating_sub(start)
    }

    pub fn write_frames(&mut self, from: u64, mut batch: crate::Batch) -> Option<Vec<u8>> {
        if self.next > 0 && from <= self.packets[self.next - 1].start {
            (self.colour, self.alpha) = (Decoder::new()?, if self.alpha.is_some() { Some(Decoder::new()?) } else { None });
            (self.next, self.shown) = (0, None);
        }
        while batch.count < batch.limit
            && let Some(packet) = self.packets.get(self.next)
        {
            self.next += 1;
            let is_due = packet.start >= from && self.shown.is_none_or(|shown| packet.start + 2000 >= shown + self.interval);
            if !is_due {
                self.arena.discard(&mut self.colour, packet.colour.clone())?;
                if let Some(decoder) = &mut self.alpha {
                    self.arena.discard(decoder, packet.alpha.clone())?;
                }
                continue;
            }
            let colour = self.arena.decode_for_output(&mut self.colour, packet.colour.clone(), &mut self.colour_frame)?;
            let alpha = match &mut self.alpha {
                Some(decoder) => self.arena.decode_for_output(decoder, packet.alpha.clone(), &mut self.alpha_frame)?,
                None => None,
            };
            if let Some(colour) = colour
                && (alpha.is_some() || packet.alpha.is_empty())
            {
                crate::video::convert_ref_with_scratch(
                    colour.as_ref(),
                    alpha.map(Decoded::as_ref),
                    self.size,
                    batch.push(packet.start),
                    &mut self.scratch,
                )?;
                self.shown = Some(packet.start);
            }
        }
        let has_ended = self.next == self.packets.len();
        (self.shown.is_some() || !has_ended).then(|| batch.finish(has_ended))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn remaining_matches_emitted_frames_across_partial_reads_and_rewind() {
        let data = include_bytes!("../tests/media/sticker.webm");
        let mut webm = Webm::open(data.to_vec(), 128, 30).unwrap();
        let bytes = webm.size.0 as usize * webm.size.1 as usize * 4;
        assert_eq!(webm.remaining(0), 30);

        let first = webm.write_frames(0, crate::Batch::new(10, bytes)).unwrap();
        assert_eq!(u64::from_le_bytes(first[16..24].try_into().unwrap()), 10);
        assert_eq!(webm.remaining(333_000), 20);

        let rest = webm.write_frames(333_000, crate::Batch::new(20, bytes)).unwrap();
        assert_eq!(u64::from_le_bytes(rest[16..24].try_into().unwrap()), 20);
        assert_eq!(webm.remaining(0), 30);
    }

    #[test]
    fn an_intra_only_frame_made_by_libvpx_declares_its_size() {
        let mut frame = [0x84, 0xc9, 0x30, 0x68, 0x40, 0x20, 0x2b, 0xe0, 0x23, 0xe8, 0x18, 0x70, 0x48, 0x38];
        assert_eq!(declared_pixels(&frame), Some(352 * 288));
        frame[6..8].copy_from_slice(&[0xff, 0xff]);
        assert_eq!(declared_pixels(&frame), None);
        frame[6..8].copy_from_slice(&[0x2b, 0xe0]);
        frame[2] ^= 1;
        assert_eq!(declared_pixels(&frame), None);
    }

    #[test]
    fn a_key_frame_without_the_sync_code_or_with_rgb_is_refused() {
        let frame = [0x82, 0x49, 0x83, 0x42, 0x00, 0x1f, 0xf0, 0x0f, 0xf0];
        assert_eq!(declared_pixels(&frame), Some(512 * 256));
        for (byte, value) in [(1, 0x48), (3, 0x43), (4, 0xe0)] {
            let mut frame = frame;
            frame[byte] = value;
            assert_eq!(declared_pixels(&frame), None);
        }
    }
}
