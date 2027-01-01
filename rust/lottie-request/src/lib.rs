#![forbid(unsafe_code)]

pub mod row;
mod wire;

use wire::{Reader, put_bytes};

pub const MAXIMUM_KEY_PATH_LENGTH: usize = 1024;
pub const MAXIMUM_OPTIONS_SIZE: usize = 1024;
pub const MAXIMUM_JSON_SIZE: usize = 32 * 1024 * 1024;
pub const MAXIMUM_COLORS: usize = 256;
pub const MAXIMUM_INSTANCES: usize = 16384;
pub const MAXIMUM_PROBE: usize = 16;
const MAXIMUM_SIDE: i32 = 16384;
const MAXIMUM_FRAME_BYTES: i64 = 256 * 1024 * 1024;
const MAXIMUM_BATCH_FRAMES: i64 = 4;
const MAXIMUM_BATCH_STEP: i32 = 2;
const BATCH_BYTE_BUDGET: i64 = 1024 * 1024;
const MAXIMUM_ROW_BYTES: i32 = MAXIMUM_SIDE * 4 + 4096;
const MAXIMUM_FRAME_INDEX: i32 = 100_000;
const LONGEST_RENDER: f64 = 16.0;
pub const TIMING_BYTES: usize = 8;
pub const MAXIMUM_REPLY_FRAME_BYTES: usize = (64 << 20) - TIMING_BYTES;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Operation {
    Open = 1,
    Render = 3,
    Close = 4,
    WarmUp = 7,
    DebugStatus = 8,
    Identify = 9,
}

impl Operation {
    pub fn from_raw(raw: u32) -> Option<Self> {
        use Operation::*;
        [Open, Render, Close, WarmUp, DebugStatus, Identify].into_iter().find(|&op| op as u32 == raw)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct FrameBatch {
    frame: i32,
    count: i32,
    step: i32,
    width: i32,
    height: i32,
    bytes_per_row: i32,
}

impl FrameBatch {
    pub fn new(frame: i32, count: i32, step: i32, width: i32, height: i32, bytes_per_row: i32) -> Option<Self> {
        let batch = Self { frame, count, step, width, height, bytes_per_row };
        let fits = (0..=MAXIMUM_FRAME_INDEX).contains(&frame)
            && (1..=MAXIMUM_BATCH_STEP).contains(&step)
            && is_valid_frame(width, height, bytes_per_row)
            && count > 0
            && i64::from(count) <= batch_capacity(i64::from(height) * i64::from(bytes_per_row))
            && (count - 1) * step <= MAXIMUM_FRAME_INDEX - frame;
        fits.then_some(batch)
    }

    pub fn fields(&self) -> [i32; 6] {
        [self.frame, self.count, self.step, self.width, self.height, self.bytes_per_row]
    }

    pub fn frame_byte_count(&self) -> usize {
        self.height as usize * self.bytes_per_row as usize
    }

    pub fn byte_count(&self) -> usize {
        self.frame_byte_count() * self.count as usize
    }

    pub fn fits(&self, start: i32, end: i32) -> bool {
        start >= 0
            && self.frame >= start
            && end <= MAXIMUM_FRAME_INDEX
            && self.frame + (self.count - 1) * self.step <= end
    }
}

fn is_valid_frame(width: i32, height: i32, bytes_per_row: i32) -> bool {
    width > 0
        && height > 0
        && width <= MAXIMUM_SIDE
        && height <= MAXIMUM_SIDE
        && bytes_per_row >= width * 4
        && bytes_per_row <= MAXIMUM_ROW_BYTES
        && bytes_per_row % 4 == 0
        && i64::from(height) * i64::from(bytes_per_row) <= MAXIMUM_FRAME_BYTES
}

fn batch_capacity(frame_bytes: i64) -> i64 {
    if frame_bytes <= 0 || frame_bytes > MAXIMUM_FRAME_BYTES {
        return 0;
    }
    MAXIMUM_BATCH_FRAMES.min((BATCH_BYTE_BUDGET / frame_bytes).max(1))
}

pub fn is_valid_timing(start: i32, end: i32, fps: i32) -> bool {
    start >= 0 && start <= end && end <= MAXIMUM_FRAME_INDEX && (1..=240).contains(&fps)
}

pub fn valid_open_lengths(options: usize, input: usize) -> bool {
    options <= MAXIMUM_OPTIONS_SIZE && (1..=MAXIMUM_JSON_SIZE).contains(&input)
}

pub fn is_valid_dimensions(width: i32, height: i32) -> bool {
    width > 0 && height > 0 && width <= MAXIMUM_SIDE && height <= MAXIMUM_SIDE
}

fn larger(x: f64, y: f64) -> f64 {
    if y >= x { y } else { x }
}

fn smaller(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Color<'a> {
    key_path: std::borrow::Cow<'a, str>,
    red: f64,
    green: f64,
    blue: f64,
}

impl<'a> Color<'a> {
    pub fn new(key_path: impl Into<std::borrow::Cow<'a, str>>, red: f64, green: f64, blue: f64) -> Option<Self> {
        let key_path = key_path.into();
        let fits = !key_path.is_empty()
            && key_path.len() <= MAXIMUM_KEY_PATH_LENGTH
            && red.is_finite()
            && green.is_finite()
            && blue.is_finite();
        let clamp = |value: f64| smaller(larger(value, 0.0), 1.0);
        fits.then(|| Self { key_path, red: clamp(red), green: clamp(green), blue: clamp(blue) })
    }

    pub fn key_path(&self) -> &str {
        &self.key_path
    }

    pub fn channels(&self) -> [f64; 3] {
        [self.red, self.green, self.blue]
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Request<'a> {
    Open { input: &'a [u8], options: &'a [u8] },
    Render { id: i64, batch: FrameBatch, colors: Vec<Color<'a>> },
    Close { id: i64 },
    WarmUp,
    DebugStatus,
    Identify(&'a [u8]),
}

impl<'a> Request<'a> {
    pub fn operation(&self) -> Operation {
        match self {
            Self::Open { .. } => Operation::Open,
            Self::Render { .. } => Operation::Render,
            Self::Close { .. } => Operation::Close,
            Self::WarmUp => Operation::WarmUp,
            Self::DebugStatus => Operation::DebugStatus,
            Self::Identify(_) => Operation::Identify,
        }
    }

    fn is_valid(&self) -> bool {
        match self {
            Self::Open { input, options } => valid_open_lengths(options.len(), input.len()),
            Self::Render { id, batch, colors } => {
                *id > 0 && colors.len() <= MAXIMUM_COLORS && batch.byte_count() <= MAXIMUM_REPLY_FRAME_BYTES
            }
            Self::Close { id } => *id > 0,
            Self::WarmUp | Self::DebugStatus => true,
            Self::Identify(prefix) => (1..=MAXIMUM_PROBE).contains(&prefix.len()),
        }
    }

    pub fn encode(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut body = Vec::new();
        match self {
            Self::Open { input, options } => {
                body.reserve_exact(8 + options.len() + input.len());
                put_bytes(&mut body, options);
                put_bytes(&mut body, input);
            }
            Self::Render { id, batch, colors, .. } => {
                body.extend_from_slice(&id.to_be_bytes());
                for value in batch.fields() {
                    body.extend_from_slice(&value.to_be_bytes());
                }
                body.extend_from_slice(&(colors.len() as u32).to_be_bytes());
                for color in colors {
                    put_bytes(&mut body, color.key_path.as_bytes());
                    for value in color.channels() {
                        body.extend_from_slice(&value.to_bits().to_be_bytes());
                    }
                }
            }
            Self::Close { id } => body.extend_from_slice(&id.to_be_bytes()),
            Self::WarmUp | Self::DebugStatus => {}
            Self::Identify(prefix) => put_bytes(&mut body, prefix),
        }
        Some(body)
    }

    pub fn decode(operation: Operation, body: &'a [u8]) -> Option<Self> {
        let mut reader = Reader(body);
        let request = Self::read(operation, &mut reader)?;
        (reader.0.is_empty() && request.is_valid()).then_some(request)
    }

    fn read(operation: Operation, body: &mut Reader<'a>) -> Option<Self> {
        match operation {
            Operation::Open => {
                let options = body.bytes(MAXIMUM_OPTIONS_SIZE)?;
                return Some(Self::Open { input: body.bytes(MAXIMUM_JSON_SIZE)?, options });
            }
            Operation::Close => return Some(Self::Close { id: body.long()? }),
            Operation::WarmUp => return Some(Self::WarmUp),
            Operation::DebugStatus => return Some(Self::DebugStatus),
            Operation::Identify => return Some(Self::Identify(body.bytes(MAXIMUM_PROBE)?)),
            Operation::Render => {}
        }
        let id = body.long()?;
        let (frame, count, step) = (body.int()?, body.int()?, body.int()?);
        let (width, height, bytes_per_row) = (body.int()?, body.int()?, body.int()?);
        let batch = FrameBatch::new(frame, count, step, width, height, bytes_per_row)?;
        let colors = body.array(MAXIMUM_COLORS, |body| {
            let key_path = body.string(MAXIMUM_KEY_PATH_LENGTH)?;
            let (red, green, blue) = (body.double()?, body.double()?, body.double()?);
            Color::new(key_path, red, green, blue)
        })?;
        Some(Self::Render { id, batch, colors })
    }

    pub fn accepts_reply(&self, body: &[u8]) -> bool {
        match self {
            Self::Open { .. } => OpenReply::decode(body).is_some(),
            Self::Render { batch, .. } => render_duration(body, batch.byte_count()).is_some(),
            Self::Close { .. } | Self::WarmUp => body.is_empty(),
            Self::DebugStatus => true,
            Self::Identify(_) => false,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct OpenReply {
    pub id: i64,
    pub start: i32,
    pub end: i32,
    pub fps: i32,
    pub width: i32,
    pub height: i32,
}

impl OpenReply {
    pub const BYTES: usize = 28;

    fn is_valid(&self) -> bool {
        self.id > 0 && is_valid_timing(self.start, self.end, self.fps) && is_valid_dimensions(self.width, self.height)
    }

    pub fn decode(body: &[u8]) -> Option<Self> {
        let mut body = Reader(body);
        let reply = Self {
            id: body.long()?,
            start: body.int()?,
            end: body.int()?,
            fps: body.int()?,
            width: body.int()?,
            height: body.int()?,
        };
        (body.0.is_empty() && reply.is_valid()).then_some(reply)
    }

    pub fn encode(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut body = self.id.to_be_bytes().to_vec();
        for value in [self.start, self.end, self.fps, self.width, self.height] {
            body.extend_from_slice(&value.to_be_bytes());
        }
        Some(body)
    }
}

pub fn render_duration(body: &[u8], frame_bytes: usize) -> Option<f64> {
    if body.len() != frame_bytes.checked_add(TIMING_BYTES)? {
        return None;
    }
    let nanoseconds = u64::from_be_bytes(*body.last_chunk()?);
    (nanoseconds <= (LONGEST_RENDER * 1e9) as u64).then(|| nanoseconds as f64 / 1e9)
}

pub fn encode_render_reply(mut frames: Vec<u8>, duration: f64) -> Option<Vec<u8>> {
    if duration.is_nan() {
        return None;
    }
    let nanoseconds = (smaller(larger(duration, 0.0), LONGEST_RENDER) * 1e9) as u64;
    frames.extend_from_slice(&nanoseconds.to_be_bytes());
    Some(frames)
}

pub fn reply_frames(body: &[u8], batch: FrameBatch) -> Option<Vec<&[u8]>> {
    let frames = body.get(..batch.byte_count())?;
    Some(frames.chunks_exact(batch.frame_byte_count()).collect())
}
