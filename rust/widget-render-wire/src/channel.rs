use crate::InvalidMessage;
use telegram_isolated_payload::{Reader, Writer};

pub const MESSAGE: usize = 33 << 20;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Header {
    pub kind: u16,
    pub reply: bool,
    pub files: usize,
    pub surfaces: usize,
    pub frame_surface: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Service<'a> {
    Open { theme: &'a str, width: f64, scale: f64, settings: &'a [u8] },
    Prewarm(f64, f64),
    Load,
    Send(&'a str),
    Theme(&'a str),
    Visible(bool),
    Size(f64, f64, f64),
    Viewport(f64, f64),
    Update(&'a [u8]),
    Input(&'a [u8]),
    Ask(&'a [u8]),
    Shown(i64),
    Destroy,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Client<'a> {
    Prepared(i64, &'a [u8]),
    Diagnostic(&'a str, &'a str),
    Reset,
    Surface(i32),
    Frame { number: i64, slot: i32, width: f64, height: f64, top: f64, sizes: i64 },
    State(&'a [u8]),
    Surfaces(&'a [u8]),
    Menu(&'a [u8]),
}

fn number(r: &mut Reader<'_>) -> Option<f64> {
    Some(f64::from_be_bytes(r.take()?))
}

fn buffer(fixed: usize, first: usize, second: usize) -> Result<Writer, InvalidMessage> {
    if fixed > MESSAGE || first > MESSAGE - fixed || second > MESSAGE - fixed - first {
        return Err(InvalidMessage);
    }
    Ok(Writer(Vec::with_capacity(fixed + first + second)))
}

impl<'a> Service<'a> {
    pub fn decode(header: Header, body: &'a [u8]) -> Result<Self, InvalidMessage> {
        if header.files != 0
            || header.surfaces != 0
            || header.reply != matches!(header.kind, 1 | 11)
            || body.len() > MESSAGE
        {
            return Err(InvalidMessage);
        }
        Self::read(header.kind, body).ok_or(InvalidMessage)
    }

    fn read(kind: u16, body: &'a [u8]) -> Option<Self> {
        let mut r = Reader(body);
        let value = match kind {
            1 => Self::Open {
                theme: r.text(MESSAGE)?,
                width: number(&mut r)?,
                scale: number(&mut r)?,
                settings: r.bytes(MESSAGE)?,
            },
            2 => Self::Prewarm(number(&mut r)?, number(&mut r)?),
            3 => Self::Load,
            4 => Self::Send(r.text(MESSAGE)?),
            5 => Self::Theme(r.text(MESSAGE)?),
            6 => Self::Visible(r.flag()?),
            7 => Self::Size(number(&mut r)?, number(&mut r)?, number(&mut r)?),
            8 => Self::Viewport(number(&mut r)?, number(&mut r)?),
            9 => Self::Update(r.bytes(MESSAGE)?),
            10 => Self::Input(r.bytes(MESSAGE)?),
            11 => return Some(Self::Ask(body)),
            12 => Self::Shown(r.integer()?),
            13 => Self::Destroy,
            _ => return None,
        };
        r.end(value)
    }

    pub fn encode(&self) -> Result<(Header, Vec<u8>), InvalidMessage> {
        let mut w = match *self {
            Self::Open { theme, settings, .. } => buffer(24, theme.len(), settings.len())?,
            Self::Send(s) | Self::Theme(s) => buffer(4, s.len(), 0)?,
            Self::Update(b) | Self::Input(b) => buffer(4, b.len(), 0)?,
            Self::Ask(b) => buffer(0, b.len(), 0)?,
            _ => Writer::default(),
        };
        let kind = match *self {
            Self::Open { theme, width, scale, settings } => {
                w.text(theme).ok_or(InvalidMessage)?;
                w.double(width);
                w.double(scale);
                w.bytes(settings).ok_or(InvalidMessage)?;
                1
            }
            Self::Prewarm(width, scale) => {
                w.double(width);
                w.double(scale);
                2
            }
            Self::Load => 3,
            Self::Send(s) => {
                w.text(s).ok_or(InvalidMessage)?;
                4
            }
            Self::Theme(s) => {
                w.text(s).ok_or(InvalidMessage)?;
                5
            }
            Self::Visible(v) => {
                w.flag(v);
                6
            }
            Self::Size(width, height, scale) => {
                w.double(width);
                w.double(height);
                w.double(scale);
                7
            }
            Self::Viewport(top, height) => {
                w.double(top);
                w.double(height);
                8
            }
            Self::Update(b) => {
                w.bytes(b).ok_or(InvalidMessage)?;
                9
            }
            Self::Input(b) => {
                w.bytes(b).ok_or(InvalidMessage)?;
                10
            }
            Self::Ask(b) => {
                w.0.extend_from_slice(b);
                11
            }
            Self::Shown(n) => {
                w.integer(n);
                12
            }
            Self::Destroy => 13,
        };
        Ok((Header { kind, reply: matches!(kind, 1 | 11), ..Header::default() }, w.0))
    }
}

impl<'a> Client<'a> {
    pub fn decode(header: Header, body: &'a [u8]) -> Result<Self, InvalidMessage> {
        let surface = header.kind == 4;
        if header.files != 0
            || header.surfaces != usize::from(surface)
            || (surface && !header.frame_surface)
            || header.reply != (header.kind == 8)
            || body.len() > MESSAGE
        {
            return Err(InvalidMessage);
        }
        Self::read(header.kind, body).ok_or(InvalidMessage)
    }

    fn read(kind: u16, body: &'a [u8]) -> Option<Self> {
        let mut r = Reader(body);
        let value = match kind {
            1 => Self::Prepared(r.integer()?, r.bytes(MESSAGE)?),
            2 => Self::Diagnostic(r.text(MESSAGE)?, r.text(MESSAGE)?),
            3 => Self::Reset,
            4 => Self::Surface(r.i32()?),
            5 => Self::Frame {
                number: r.integer()?,
                slot: r.i32()?,
                width: number(&mut r)?,
                height: number(&mut r)?,
                top: number(&mut r)?,
                sizes: r.integer()?,
            },
            6 => Self::State(r.bytes(MESSAGE)?),
            7 => Self::Surfaces(r.bytes(MESSAGE)?),
            8 => return Some(Self::Menu(body)),
            _ => return None,
        };
        r.end(value)
    }

    pub fn encode(&self) -> Result<(Header, Vec<u8>), InvalidMessage> {
        let mut w = match *self {
            Self::Prepared(_, b) => buffer(12, b.len(), 0)?,
            Self::Diagnostic(a, b) => buffer(8, a.len(), b.len())?,
            Self::State(b) | Self::Surfaces(b) => buffer(4, b.len(), 0)?,
            Self::Menu(b) => buffer(0, b.len(), 0)?,
            Self::Frame { .. } => Writer(Vec::with_capacity(44)),
            _ => Writer::default(),
        };
        let kind = match *self {
            Self::Prepared(n, b) => {
                w.integer(n);
                w.bytes(b).ok_or(InvalidMessage)?;
                1
            }
            Self::Diagnostic(a, b) => {
                w.text(a).ok_or(InvalidMessage)?;
                w.text(b).ok_or(InvalidMessage)?;
                2
            }
            Self::Reset => 3,
            Self::Surface(slot) => {
                w.i32(slot);
                4
            }
            Self::Frame { number, slot, width, height, top, sizes } => {
                w.integer(number);
                w.i32(slot);
                w.double(width);
                w.double(height);
                w.double(top);
                w.integer(sizes);
                5
            }
            Self::State(b) => {
                w.bytes(b).ok_or(InvalidMessage)?;
                6
            }
            Self::Surfaces(b) => {
                w.bytes(b).ok_or(InvalidMessage)?;
                7
            }
            Self::Menu(b) => {
                w.0.extend_from_slice(b);
                8
            }
        };
        Ok((
            Header { kind, reply: kind == 8, surfaces: usize::from(kind == 4), frame_surface: kind == 4, files: 0 },
            w.0,
        ))
    }
}

pub fn open_reply(body: &[u8]) -> Result<Option<&str>, InvalidMessage> {
    let mut r = Reader(body);
    let error = r.optional(|r| r.text(4096)).ok_or(InvalidMessage)?;
    r.end(error).ok_or(InvalidMessage)
}

pub fn open_reply_header(body_len: usize, head: &[u8]) -> Result<Option<usize>, InvalidMessage> {
    let mut r = Reader(head);
    let has_error = r.flag().ok_or(InvalidMessage)?;
    if !has_error {
        return (body_len == 1 && r.0.is_empty()).then_some(None).ok_or(InvalidMessage);
    }
    let len = u32::from_be_bytes(r.take().ok_or(InvalidMessage)?) as usize;
    if r.0.is_empty() && len <= 4096 && body_len == 5usize.checked_add(len).ok_or(InvalidMessage)? {
        Ok(Some(len))
    } else {
        Err(InvalidMessage)
    }
}

pub fn encode_open_reply(error: Option<&str>) -> Result<Vec<u8>, InvalidMessage> {
    if error.is_some_and(|s| s.len() > 4096) {
        return Err(InvalidMessage);
    }
    let mut w = Writer::default();
    w.optional(error, |w, s| w.text(s)).ok_or(InvalidMessage)?;
    Ok(w.0)
}

pub fn menu_reply(body: &[u8]) -> Result<i32, InvalidMessage> {
    Ok(i32::from_be_bytes(body.try_into().map_err(|_| InvalidMessage)?))
}

pub fn encode_menu_reply(choice: i64) -> [u8; 4] {
    (choice as i32).to_be_bytes()
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ServiceFrame {
    Open { theme_len: usize, width: f64, scale: f64, settings_len: usize },
    Prewarm(f64, f64),
    Load,
    Send(usize),
    Theme(usize),
    Visible(bool),
    Size(f64, f64, f64),
    Viewport(f64, f64),
    Update(usize),
    Input(usize),
    Ask,
    Shown(i64),
    Destroy,
}

impl ServiceFrame {
    pub fn decode(header: Header, body_len: usize, head: &[u8]) -> Result<Self, InvalidMessage> {
        if header.files != 0
            || header.surfaces != 0
            || header.reply != matches!(header.kind, 1 | 11)
            || body_len > MESSAGE
        {
            return Err(InvalidMessage);
        }
        Self::read(header.kind, body_len, head).ok_or(InvalidMessage)
    }

    fn read(kind: u16, body_len: usize, head: &[u8]) -> Option<Self> {
        let mut r = Reader(head);
        let value = match kind {
            1 => {
                let theme_len = u32::from_be_bytes(r.take()?) as usize;
                let width = number(&mut r)?;
                let scale = number(&mut r)?;
                let settings_len = u32::from_be_bytes(r.take()?) as usize;
                if theme_len > MESSAGE || settings_len > MESSAGE || body_len != 24usize.checked_add(theme_len)?.checked_add(settings_len)? {
                    return None;
                }
                Self::Open { theme_len, width, scale, settings_len }
            }
            2 if body_len == 16 => Self::Prewarm(number(&mut r)?, number(&mut r)?),
            3 if body_len == 0 => Self::Load,
            4 | 5 | 9 | 10 => {
                let len = u32::from_be_bytes(r.take()?) as usize;
                if len > MESSAGE || body_len != 4usize.checked_add(len)? {
                    return None;
                }
                match kind {
                    4 => Self::Send(len),
                    5 => Self::Theme(len),
                    9 => Self::Update(len),
                    _ => Self::Input(len),
                }
            }
            6 if body_len == 1 => Self::Visible(r.flag()?),
            7 if body_len == 24 => Self::Size(number(&mut r)?, number(&mut r)?, number(&mut r)?),
            8 if body_len == 16 => Self::Viewport(number(&mut r)?, number(&mut r)?),
            11 => Self::Ask,
            12 if body_len == 8 => Self::Shown(r.integer()?),
            13 if body_len == 0 => Self::Destroy,
            _ => return None,
        };
        r.end(value)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ClientFrame {
    Prepared(i64, usize),
    Diagnostic(usize, usize),
    Reset,
    Surface(i32),
    Frame { number: i64, slot: i32, width: f64, height: f64, top: f64, sizes: i64 },
    State(usize),
    Surfaces(usize),
    Menu,
}

impl ClientFrame {
    pub fn decode(header: Header, body_len: usize, head: &[u8]) -> Result<Self, InvalidMessage> {
        let surface = header.kind == 4;
        if header.files != 0
            || header.surfaces != usize::from(surface)
            || (surface && !header.frame_surface)
            || header.reply != (header.kind == 8)
            || body_len > MESSAGE
        {
            return Err(InvalidMessage);
        }
        Self::read(header.kind, body_len, head).ok_or(InvalidMessage)
    }

    fn read(kind: u16, body_len: usize, head: &[u8]) -> Option<Self> {
        let mut r = Reader(head);
        let value = match kind {
            1 => {
                let source_bytes = r.integer()?;
                let len = u32::from_be_bytes(r.take()?) as usize;
                if len > MESSAGE || body_len != 12usize.checked_add(len)? {
                    return None;
                }
                Self::Prepared(source_bytes, len)
            }
            2 => {
                let first = u32::from_be_bytes(r.take()?) as usize;
                let second = u32::from_be_bytes(r.take()?) as usize;
                if first > MESSAGE || second > MESSAGE || body_len != 8usize.checked_add(first)?.checked_add(second)? {
                    return None;
                }
                Self::Diagnostic(first, second)
            }
            3 if body_len == 0 => Self::Reset,
            4 if body_len == 4 => Self::Surface(r.i32()?),
            5 if body_len == 44 => Self::Frame {
                number: r.integer()?,
                slot: r.i32()?,
                width: number(&mut r)?,
                height: number(&mut r)?,
                top: number(&mut r)?,
                sizes: r.integer()?,
            },
            6 | 7 => {
                let len = u32::from_be_bytes(r.take()?) as usize;
                if len > MESSAGE || body_len != 4usize.checked_add(len)? {
                    return None;
                }
                if kind == 6 { Self::State(len) } else { Self::Surfaces(len) }
            }
            8 => Self::Menu,
            _ => return None,
        };
        r.end(value)
    }
}
