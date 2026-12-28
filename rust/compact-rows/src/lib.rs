#![forbid(unsafe_code)]

mod card;
mod stream;
pub use stream::map_prefix;

pub use card::{Card, CardKind, Measurement};
pub use stream::{Range, Refusal, Reveal, Tracks, Window};

pub const RIGHT_HEIGHT: f64 = 16.0;
pub const DATE_GAP: f64 = 10.0;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub size: Size,
}

fn minimum(origin: f64, length: f64) -> f64 {
    origin + if length > 0.0 || (cfg!(target_vendor = "apple") && length.is_nan()) { 0.0 } else { length }
}

impl Rect {
    fn finite(&self) -> bool {
        self.x.is_finite() && self.y.is_finite() && self.size.width.is_finite() && self.size.height.is_finite()
    }

    pub fn offset(self, dx: f64, dy: f64) -> Self {
        if self.x == f64::INFINITY || self.y == f64::INFINITY {
            return self;
        }
        Self {
            x: minimum(self.x, self.size.width) + dx,
            y: minimum(self.y, self.size.height) + dy,
            size: Size { width: self.size.width.abs(), height: self.size.height.abs() },
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct RightFrames {
    pub date: Option<Rect>,
    pub state: Option<Rect>,
    pub read: Option<Rect>,
    pub sending: Option<Rect>,
    pub failed: Option<Rect>,
    pub effect: Option<Rect>,
    pub width: f64,
}

impl RightFrames {
    pub fn size(&self) -> Size {
        Size { width: self.width, height: if self.width > 0.0 { RIGHT_HEIGHT } else { 0.0 } }
    }

    pub fn offset(&self, dx: f64, dy: f64) -> Self {
        let shift = |r: Rect| r.offset(dx, dy);
        Self {
            date: self.date.map(shift),
            state: self.state.map(shift),
            read: self.read.map(shift),
            sending: self.sending.map(shift),
            failed: self.failed.map(shift),
            effect: self.effect.map(shift),
            width: self.width,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LastLine {
    pub width: f64,
    pub single: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Body {
    pub size: Size,
    pub last_line: Option<LastLine>,
    pub forces_line: bool,
}

impl Body {
    pub fn measured(size: Size, lines: usize, trimmed_width: f64, line_rtl: bool, interface_rtl: bool) -> Self {
        let forces_line = lines != 0 && line_rtl != interface_rtl;
        let last_line =
            (lines != 0 && !forces_line).then(|| LastLine { width: trimmed_width.ceil(), single: lines == 1 });
        Self { size, last_line, forces_line }
    }
}

pub fn monoforum_inset(vertical: bool, incoming: bool, list: bool, wide_width: f64, topic_inset: f64) -> f64 {
    if vertical && (incoming || list || wide_width > 0.0) { topic_inset } else { 0.0 }
}

pub fn list_left_inset(left: f64, avatar_column: bool) -> f64 {
    if avatar_column { left + 46.0 } else { left }
}

pub fn inner_inset(padding: f64) -> f64 {
    padding * 2.0 + 6.0
}

#[derive(Debug, Default)]
pub struct Plan {
    pub height: Option<f64>,
    pub bubble: Option<Rect>,
    pub content: Option<Rect>,
    pub stamp: Option<Rect>,
    pub badge: Option<Rect>,
    pub fact: Option<Rect>,
    pub reactions: Option<Rect>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Row {
    pub block_width: f64,
    pub leading: bool,
    pub height: f64,
    pub bubble: Rect,
    pub content: Rect,
    pub stamp: Rect,
    pub badge: Option<Rect>,
    pub fact: Option<Rect>,
    pub reactions: Option<Rect>,
}

fn finite(value: Option<f64>) -> f64 {
    value.filter(|x| x.is_finite()).unwrap_or_default()
}

impl Plan {
    pub fn row(&self, block: Option<f64>, leading: bool) -> Row {
        Row {
            block_width: finite(block),
            leading,
            height: finite(self.height),
            bubble: self.bubble.filter(Rect::finite).unwrap_or_default(),
            content: self.content.filter(Rect::finite).unwrap_or_default(),
            stamp: self.stamp.filter(Rect::finite).unwrap_or_default(),
            badge: self.badge.filter(Rect::finite),
            fact: self.fact.filter(Rect::finite),
            reactions: self.reactions.filter(Rect::finite),
        }
    }
}
