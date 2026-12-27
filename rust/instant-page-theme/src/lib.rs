#![forbid(unsafe_code)]

mod chat;
mod reader;

pub use chat::{Chat, Metrics, chat};
pub use reader::reader;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Light,
    Dark,
    Sepia,
    Gray,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Category {
    Kicker,
    Header,
    Subheader,
    Paragraph,
    Caption,
    Credit,
    Table,
    Article,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Style {
    Sans,
    Serif,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Weight {
    Regular,
    Medium,
    Semibold,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Attributes<C> {
    pub style: Style,
    pub size: f64,
    pub spacing: f64,
    pub weight: Weight,
    pub color: C,
    pub underline: bool,
}

impl<C> Attributes<C> {
    fn new(size: f64, spacing: f64, color: C) -> Self {
        Self { style: Style::Sans, size, spacing, weight: Weight::Regular, color, underline: false }
    }

    fn heading(size: f64, spacing: f64, color: C) -> Self {
        Self { style: Style::Serif, weight: Weight::Medium, ..Self::new(size, spacing, color) }
    }

    pub fn scaled(mut self, multiplier: f64, force_serif: bool) -> Self {
        self.size = (self.size * multiplier).floor();
        if force_serif {
            self.style = Style::Serif;
        }
        self
    }
}

pub trait Color: Copy {
    fn rgb(rgb: u32, alpha: f64) -> Self;
    fn clear() -> Self;
    fn alpha(self) -> f64;
    fn with_alpha(self, alpha: f64) -> Self;
    fn darker(self, amount: f64) -> Self;
    fn blended(self, fraction: f64, other: Self) -> Self;
}

#[derive(Clone, Debug, PartialEq)]
pub struct Theme<C> {
    pub kind: Kind,
    pub text: [Attributes<C>; 8],
    pub serif: bool,
    pub background: C,
    pub code: C,
    pub link: C,
    pub text_highlight: C,
    pub link_highlight: C,
    pub marker: C,
    pub panel: C,
    pub panel_highlight: C,
    pub panel_primary: C,
    pub panel_secondary: C,
    pub panel_accent: C,
    pub table_border: C,
    pub table_header: C,
    pub control: C,
    pub image_tint: Option<C>,
    pub overlay: C,
    pub separator: C,
    pub quote: C,
    pub danger: C,
    pub success: C,
    pub checklist_border: C,
    pub checkbox_fill: C,
    pub checkbox_foreground: C,
}

impl<C: Copy> Theme<C> {
    pub fn scaled(mut self, multiplier: f64, force_serif: bool) -> Self {
        self.serif = force_serif;
        self.text = self.text.map(|a| a.scaled(multiplier, force_serif));
        self
    }

    pub fn attributes(&self, category: Category, link: bool) -> Attributes<C> {
        Attributes { underline: link, ..self.text[category as usize] }
    }

    pub fn heading(&self, level: i32, link: bool) -> Attributes<C> {
        let level = level.clamp(1, 6);
        if level == 1 {
            return self.attributes(Category::Header, link);
        }
        let sub = self.attributes(Category::Subheader, link);
        if level == 2 {
            return sub;
        }
        let size = (f64::from(23 - level) * (sub.size / 22.0)).floor();
        Attributes { underline: link, ..Attributes::heading(size, sub.spacing, sub.color) }
    }
}
