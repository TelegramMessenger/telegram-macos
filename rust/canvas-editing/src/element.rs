use crate::{Color, Element};
use std::sync::Arc;
use telegram_canvas_strokes::Point;

#[derive(Clone, Debug, PartialEq)]
pub struct Text {
    pub style: u8,
    pub font: u8,
    pub alignment: u8,
    pub color: Color,
    pub font_size: f64,
    pub width: f64,
    pub string: Arc<str>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Shape {
    pub kind: u8,
    pub draw: u8,
    pub color: Color,
    pub line_width: f64,
    pub size: [f64; 2],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Bubble {
    pub draw: u8,
    pub color: Color,
    pub line_width: f64,
    pub size: [f64; 2],
    pub tail: Point,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Vector {
    pub kind: u8,
    pub color: Color,
    pub line_width: f64,
    pub start: Point,
    pub end: Point,
    pub mid: Point,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Look {
    pub style: u8,
    pub custom: Option<Color>,
}

pub mod style {
    pub const WHITE: u8 = 0;
    pub const BLACK: u8 = 1;
    pub const TRANSPARENT: u8 = 2;
    pub const CUSTOM: u8 = 3;
}

impl Look {
    pub fn color(&self) -> Color {
        self.custom.unwrap_or(Color::WHITE)
    }

    pub fn set_color(&mut self, color: Color) {
        self.custom = (color != Color::WHITE).then_some(color);
        self.style = if self.custom.is_none() { style::WHITE } else { style::CUSTOM };
    }

    pub fn cycle(&mut self, has_preview: bool) {
        self.style = match self.style {
            style::WHITE => style::BLACK,
            _ if has_preview => style::WHITE,
            style::BLACK => style::TRANSPARENT,
            style::TRANSPARENT if self.custom.is_some() => style::CUSTOM,
            _ => style::WHITE,
        };
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Content {
    Text(Text),
    Sticker { base: [f64; 2], camera_inset: bool },
    Location(Look),
    Link { look: Look, preview: bool },
    Reaction { dark: bool },
    Weather(Look),
    Shape(Shape),
    Bubble(Bubble),
    Vector(Vector),
}

#[derive(Clone, Debug)]
pub struct Item {
    pub id: i64,
    pub payload: u64,
    pub position: Point,
    pub scale: f64,
    pub rotation: f64,
    pub mirrored: bool,
    pub reference: [f64; 2],
    pub measured: [f64; 2],
    pub content: Content,
}

impl PartialEq for Item {
    fn eq(&self, other: &Self) -> bool {
        self.id == other.id
            && self.payload == other.payload
            && self.position == other.position
            && self.scale == other.scale
            && self.rotation == other.rotation
            && self.mirrored == other.mirrored
            && self.reference == other.reference
            && self.content == other.content
    }
}

pub fn reaction_size([width, height]: [f64; 2]) -> [f64; 2] {
    let quarter = if height < width { height } else { width } * 0.25;
    let side = if quarter >= 10.0 { quarter } else { 10.0 };
    [side, side]
}

impl Item {
    pub fn is_vector(&self) -> bool {
        matches!(self.content, Content::Vector(_))
    }

    pub fn middle(&self) -> Point {
        match &self.content {
            Content::Vector(vector) => [0, 1].map(|axis| (vector.start[axis] + vector.end[axis]) / 2.0),
            _ => self.position,
        }
    }

    pub fn is_badge(&self) -> bool {
        matches!(
            self.content,
            Content::Location(_) | Content::Link { .. } | Content::Reaction { .. } | Content::Weather(_)
        )
    }

    pub fn is_reaction(&self) -> bool {
        matches!(self.content, Content::Reaction { .. })
    }

    pub fn next_badge_style(&mut self) {
        match &mut self.content {
            Content::Location(look) | Content::Weather(look) => look.cycle(false),
            Content::Link { look, preview } => look.cycle(*preview),
            Content::Reaction { dark } => *dark = !*dark,
            _ => {}
        }
    }

    pub fn size(&self) -> [f64; 2] {
        match &self.content {
            Content::Text(_) | Content::Location(_) | Content::Link { .. } | Content::Weather(_) => self.measured,
            Content::Sticker { base, .. } => *base,
            Content::Reaction { .. } => reaction_size(self.reference),
            Content::Shape(shape) => shape.size,
            Content::Bubble(bubble) => bubble.size,
            Content::Vector(_) => [0.0, 0.0],
        }
    }

    pub fn selection_size(&self) -> [f64; 2] {
        let [width, height] = self.size();
        if matches!(self.content, Content::Sticker { .. }) {
            let side = if height >= width { height } else { width };
            return [side, side];
        }
        [width, height]
    }
}

impl Element for Item {
    fn id(&self) -> i64 {
        self.id
    }

    fn typed_text(&self) -> Option<&str> {
        match &self.content {
            Content::Text(text) => Some(&text.string),
            _ => None,
        }
    }

    fn color(&self) -> Option<Color> {
        match &self.content {
            Content::Text(text) => Some(text.color),
            Content::Location(look) | Content::Weather(look) => Some(look.color()),
            Content::Link { look, preview } => (!preview).then(|| look.color()),
            Content::Sticker { .. } | Content::Reaction { .. } => None,
            Content::Shape(shape) => Some(shape.color),
            Content::Bubble(bubble) => Some(bubble.color),
            Content::Vector(vector) => Some(vector.color),
        }
    }

    fn size_value(&self) -> Option<f64> {
        match &self.content {
            Content::Text(text) => Some(text.font_size),
            Content::Shape(shape) => (shape.draw == 1).then_some(shape.line_width),
            Content::Bubble(bubble) => (bubble.draw == 1).then_some(bubble.line_width),
            Content::Vector(vector) => Some(vector.line_width),
            _ => None,
        }
    }

    fn set_color(&mut self, color: Color) {
        match &mut self.content {
            Content::Text(text) => text.color = color,
            Content::Location(look) | Content::Weather(look) | Content::Link { look, .. } => look.set_color(color),
            Content::Sticker { .. } | Content::Reaction { .. } => {}
            Content::Shape(shape) => shape.color = color,
            Content::Bubble(bubble) => bubble.color = color,
            Content::Vector(vector) => vector.color = color,
        }
    }

    fn set_size_value(&mut self, size: f64) {
        let least = if size < 1.0 { size } else { 1.0 };
        let size = if least >= 0.0 { least } else { 0.0 };
        match &mut self.content {
            Content::Text(text) => text.font_size = size,
            Content::Shape(shape) => shape.line_width = size,
            Content::Bubble(bubble) => bubble.line_width = size,
            Content::Vector(vector) => vector.line_width = size,
            _ => {}
        }
    }
}
