use crate::{
    pictures::{fit, premultiply},
    video::{Frame, average, convert},
};
use client_vp9::{Decoder, Picture};
use openh264::formats::YUVSource;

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

fn split(packet: &[u8]) -> Option<Vec<&[u8]>> {
    let last = *packet.last()?;
    let (width, count) = (usize::from(last >> 3 & 3) + 1, usize::from(last & 7) + 1);
    let Some(end) = packet.len().checked_sub(2 + width * count).filter(|end| last & 0xe0 == 0xc0 && packet[*end] == last) else {
        return Some(vec![packet]);
    };
    let (mut frames, index) = packet.split_at(end);
    index[1..=width * count]
        .chunks_exact(width)
        .map(|size| {
            let (frame, rest) = frames.split_at_checked(size.iter().rfold(0, |sum, byte| sum << 8 | usize::from(*byte)))?;
            frames = rest;
            Some(frame)
        })
        .collect()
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
        bits.read(28)?;
    } else {
        let is_intra_only = !is_shown && bits.read(1)? == 1;
        bits.read(if is_resilient { 0 } else { 2 })?;
        if is_intra_only {
            bits.read(32)?;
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

impl Budget {
    fn frames(&mut self, packet: &[u8]) -> Option<Vec<Vec<u8>>> {
        if packet.len() > MAX_PACKET {
            return None;
        }
        let mut frames = Vec::new();
        for frame in split(packet)? {
            self.largest = self.largest.max(declared_pixels(frame)?);
            self.left = self.left.checked_sub(self.largest)?;
            if split(frame)?.len() != 1 {
                return None;
            }
            frames.push(if is_repeat(frame) { frame[..1].to_vec() } else { frame.to_vec() });
        }
        Some(frames)
    }
}

struct Packet {
    start: u64,
    colour: Vec<Vec<u8>>,
    alpha: Vec<Vec<u8>>,
}

pub struct Webm {
    pub size: (u32, u32),
    pub duration: u64,
    interval: u64,
    packets: Vec<Packet>,
    colour: Decoder,
    alpha: Decoder,
    next: usize,
    shown: Option<u64>,
}

impl Webm {
    pub fn open(mut data: &[u8], edge: u32, fps: u32) -> Option<Self> {
        let (mut scale, mut ticks, mut time, mut track) = (1_000_000, None, 0, None);
        let (mut colours, mut alphas) = (Budget { largest: 0, left: MAX_PIXELS }, Budget { largest: 0, left: MAX_PIXELS });
        let mut packets: Vec<Packet> = Vec::new();
        while !data.is_empty() {
            let (id, body) = element(&mut data)?;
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
            packets.push(Packet { start, colour: colours.frames(picture)?, alpha: extra.map_or(Some(Vec::new()), |extra| alphas.frames(extra))? });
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
            packets,
            colour: Decoder::new()?,
            alpha: Decoder::new()?,
            next: 0,
            shown: None,
        })
    }

    pub fn frames(&mut self, from: u64, count: usize) -> Option<(Vec<Frame>, bool)> {
        if self.next > 0 && from <= self.packets[self.next - 1].start {
            (self.colour, self.alpha) = (Decoder::new()?, Decoder::new()?);
            (self.next, self.shown) = (0, None);
        }
        let mut frames = Vec::new();
        while frames.len() < count
            && let Some(packet) = self.packets.get(self.next)
        {
            self.next += 1;
            let (colour, alpha) = (decode(&mut self.colour, &packet.colour)?, decode(&mut self.alpha, &packet.alpha)?);
            let is_due = packet.start >= from && self.shown.is_none_or(|shown| packet.start + 2000 >= shown + self.interval);
            if is_due
                && let Some(colour) = colour
                && (alpha.is_some() || packet.alpha.is_empty())
            {
                frames.push(Frame { start: packet.start, pixels: paint(&colour, alpha.as_ref(), self.size)? });
                self.shown = Some(packet.start);
            }
        }
        let has_ended = self.next == self.packets.len();
        (self.shown.is_some() || !has_ended).then_some((frames, has_ended))
    }
}

fn decode(decoder: &mut Decoder, frames: &[Vec<u8>]) -> Option<Option<Picture>> {
    frames.iter().try_fold(None, |last, frame| Some(decoder.decode_frame(frame).ok()?.or(last)))
}

fn paint(colour: &Picture, alpha: Option<&Picture>, size: (u32, u32)) -> Option<Vec<u8>> {
    let mut pixels = convert(&Planes(colour), size, colour.is_bt709, colour.is_full_range)?;
    if let Some(alpha) = alpha.map(Planes) {
        let mask = average(alpha.y(), alpha.strides().0, alpha.dimensions(), size)?;
        for (pixel, value) in pixels.chunks_exact_mut(4).zip(mask) {
            pixel[3] = value;
        }
        premultiply(&mut pixels);
    }
    Some(pixels)
}

struct Planes<'a>(&'a Picture);

impl YUVSource for Planes<'_> {
    fn dimensions(&self) -> (usize, usize) {
        (self.0.width, self.0.height)
    }

    fn strides(&self) -> (usize, usize, usize) {
        self.0.strides.into()
    }

    fn y(&self) -> &[u8] {
        &self.0.planes[0]
    }

    fn u(&self) -> &[u8] {
        &self.0.planes[1]
    }

    fn v(&self) -> &[u8] {
        &self.0.planes[2]
    }
}
