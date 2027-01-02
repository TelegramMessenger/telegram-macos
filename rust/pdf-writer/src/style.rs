#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Layout {
    pub width: f64,
    pub height: f64,
    pub margin: f64,
    pub maximum_pages: usize,
    pub maximum_bytes: usize,
}

impl Layout {
    pub fn is_valid(&self) -> bool {
        self.width.is_finite()
            && self.height.is_finite()
            && self.margin.is_finite()
            && self.margin >= 0.0
            && self.width > 2.0 * self.margin
            && self.height > 2.0 * self.margin
            && self.maximum_pages > 0
            && self.maximum_bytes > 0
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Alignment {
    #[default]
    Leading,
    Center,
    Trailing,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Style {
    pub font: usize,
    pub size: f64,
    pub is_bold: bool,
    pub is_italic: bool,
    pub color: [f64; 3],
    pub background: Option<[f64; 3]>,
    pub is_underlined: bool,
    pub is_struck: bool,
    pub rise: f64,
    pub kern: f64,
    pub alignment: Alignment,
}

impl Default for Style {
    fn default() -> Self {
        Self {
            font: 0,
            size: 12.0,
            is_bold: false,
            is_italic: false,
            color: [0.0; 3],
            background: None,
            is_underlined: false,
            is_struck: false,
            rise: 0.0,
            kern: 0.0,
            alignment: Alignment::Leading,
        }
    }
}

impl Style {
    pub(crate) fn bounded(&self) -> Self {
        let color = |color: [f64; 3]| color.map(|part| if part.is_finite() { part.clamp(0.0, 1.0) } else { 0.0 });
        let number = |value: f64| if value.is_finite() { value.clamp(-1000.0, 1000.0) } else { 0.0 };
        Self {
            size: if self.size.is_finite() && self.size > 0.0 { self.size.min(1000.0) } else { 12.0 },
            color: color(self.color),
            background: self.background.map(color),
            rise: number(self.rise),
            kern: number(self.kern),
            ..*self
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Run {
    pub end: usize,
    pub style: Style,
}
