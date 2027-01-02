use crate::{Host, subset};
use open_type::{Face, Font, is_default_ignorable};
use path_raster::uint;
use std::collections::HashMap;
use std::ops::Range;
use telegram_characters::{canonical, cluster_end};

pub struct Code {
    pub glyph: u16,
    text: Range<usize>,
}

pub struct Typeface<'a> {
    pub name: String,
    pub font: Font<'a>,
    pub ascent: f64,
    pub descent: f64,
    pub leading: f64,
    pub underline_position: f64,
    pub underline_thickness: f64,
    pub x_height: f64,
    pub cap_height: f64,
    pub bounds: [f64; 4],
    pub italic_angle: f64,
    pub is_bold: bool,
    pub is_slanted: bool,
    pub codes: Vec<Code>,
    file: usize,
    face: Face<'a>,
    glyph_count: usize,
    texts: String,
    numbers: HashMap<(u16, String), u16>,
}

impl<'a> Typeface<'a> {
    pub fn new(file: usize, font: &'a [u8]) -> Option<Self> {
        let face = Face::faces(font).into_iter().next()?;
        if !face.has(b"glyf") || !face.has(b"loca") {
            return None;
        }
        let (head, hhea) = (face.table(b"head")?, face.table(b"hhea")?);
        let glyph_count = uint(face.table(b"maxp")?, 4, 2).filter(|&count| count > 0)?;
        let units = uint(head, 18, 2).filter(|units| (16..=16_384).contains(units))? as f64;
        let font = Font::new(&face)?;
        let metrics = face.table(b"OS/2");
        let permission = metrics.and_then(|table| uint(table, 8, 2)).unwrap_or(0);
        if permission & 0xF == 2 || permission & 0x300 != 0 {
            return None;
        }
        let em = |table: Option<&[u8]>, at: usize| {
            table.and_then(|table| uint(table, at, 2)).map(|value| f64::from(value as u16 as i16) / units)
        };
        let bounded =
            |value: Option<f64>, fallback: f64| value.filter(|&value| value > 0.0 && value <= 4.0).unwrap_or(fallback);
        let post = face.table(b"post");
        let extended = metrics.filter(|table| uint(table, 0, 2).unwrap_or(0) >= 2);
        let names = face.names();
        let full_name = names.post_script.first().or(names.family.first()).map_or("Font", String::as_str);
        let allowed = |letter: &char| letter.is_ascii_alphanumeric() || *letter == '-';
        let italic_angle =
            post.and_then(|post| uint(post, 4, 4)).map_or(0.0, |angle| f64::from(angle as u32 as i32) / 65_536.0);
        let weight = metrics.and_then(|table| uint(table, 4, 2)).unwrap_or(0);
        let is_slanted = |style: &String| style.contains("Italic") || style.contains("Oblique");
        Some(Self {
            name: full_name.chars().filter(allowed).take(63).collect(),
            font,
            ascent: bounded(em(Some(hhea), 4), 0.9),
            descent: bounded(em(Some(hhea), 6).map(|value| -value), 0.25),
            leading: bounded(em(Some(hhea), 8), 0.0),
            underline_position: em(post, 8).filter(|value| (-1.0..=0.0).contains(value)).unwrap_or(-0.1),
            underline_thickness: bounded(em(post, 10), 0.05),
            x_height: bounded(em(extended, 86), 0.5),
            cap_height: bounded(em(extended, 88), 0.7),
            bounds: [36, 38, 40, 42].map(|at| em(Some(head), at).unwrap_or(0.0) * 1000.0),
            italic_angle,
            is_bold: weight >= 600 || names.style.iter().any(|style| style.contains("Bold")),
            is_slanted: italic_angle != 0.0 || names.style.iter().any(is_slanted),
            codes: vec![Code { glyph: 0, text: 0..0 }],
            file,
            face,
            glyph_count,
            texts: String::new(),
            numbers: HashMap::new(),
        })
    }

    pub fn shape(&self, cluster: &str, composed: &str) -> Option<Vec<(u16, String)>> {
        let is_hidden = |scalar: char| is_default_ignorable(u32::from(scalar));
        let visible = composed.chars().filter(|&scalar| !is_hidden(scalar)).count();
        if visible == 0 {
            return Some(Vec::new());
        }
        if visible > 1
            && cluster_end(composed, 0) == composed.len()
            && let Some(joined) = self.font.shape(composed)
            && let [glyph] = joined.glyphs[..]
        {
            return Some(vec![(glyph, cluster.to_owned())]);
        }
        let (mut shape, mut pending): (Vec<(u16, String)>, _) = (Vec::with_capacity(visible), String::new());
        for scalar in composed.chars() {
            pending.push(scalar);
            if !is_hidden(scalar) {
                shape.push((self.glyph(scalar)?, std::mem::take(&mut pending)));
            }
        }
        match &mut shape[..] {
            [(_, text)] => *text = cluster.to_owned(),
            [.., (_, text)] => text.push_str(&pending),
            [] => {}
        }
        Some(shape)
    }

    pub fn missing(&self, cluster: &str) -> Option<char> {
        cluster.chars().find(|&scalar| !is_default_ignorable(u32::from(scalar)) && self.glyph(scalar).is_none())
    }

    fn glyph(&self, scalar: char) -> Option<u16> {
        self.font.glyph(scalar).filter(|&glyph| glyph != 0)
    }

    pub fn code(&mut self, glyph: u16, text: &str) -> Option<u16> {
        let key = (glyph, canonical(text).into_owned());
        if let Some(&number) = self.numbers.get(&key) {
            return Some(number);
        }
        let number = u16::try_from(self.codes.len()).ok()?;
        let start = self.texts.len();
        self.texts.push_str(text);
        self.codes.push(Code { glyph, text: start..self.texts.len() });
        self.numbers.insert(key, number);
        Some(number)
    }

    pub fn text_of(&self, code: &Code) -> &str {
        &self.texts[code.text.clone()]
    }

    pub fn program(&self, host: &mut impl Host<'a>) -> Option<Vec<u8>> {
        let used = self.codes.iter().map(|code| code.glyph);
        subset::program(&self.face, self.glyph_count, used, |start, count| host.outline(self.file, start, count))
    }
}
