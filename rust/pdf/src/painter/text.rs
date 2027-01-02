use super::{
    Bytes, Contour, Dict, Face, Font, Matrix, Object, Painter, Point, Rc, RefCell, named, number, point, transform,
};
use crate::{
    canvas::{self, MOST_POINTS, TOLERANCE},
    font::Letter,
};
use path_raster::Lines;

pub(super) struct Piece {
    end: Point,
    size: f64,
    width: f64,
    direction: Point,
}

/// The `ActualText` of the marked content being read: shown once in place of its glyphs.
pub(super) struct Replacement {
    pub(super) text: String,
    pub(super) depth: usize,
    shown: bool,
}

impl Replacement {
    pub(super) fn decode(bytes: &[u8]) -> Self {
        let text = if let Some(rest) = bytes.strip_prefix(&[0xfe, 0xff]) {
            String::from_utf16_lossy(
                &rest.as_chunks::<2>().0.iter().map(|&pair| u16::from_be_bytes(pair)).collect::<Vec<_>>(),
            )
        } else if let Some(rest) = bytes.strip_prefix(&[0xff, 0xfe]) {
            String::from_utf16_lossy(
                &rest.as_chunks::<2>().0.iter().map(|&pair| u16::from_le_bytes(pair)).collect::<Vec<_>>(),
            )
        } else if let Some(rest) = bytes.strip_prefix(&[0xef, 0xbb, 0xbf]) {
            String::from_utf8_lossy(rest).into_owned()
        } else {
            bytes.iter().map(|&byte| char::from(byte)).collect()
        };
        Self { text, depth: 0, shown: false }
    }

    pub(super) fn at(mut self, depth: usize) -> Self {
        self.depth = depth;
        self
    }
}

/// The letters of U+FB00 to U+FB06, which fonts draw as one glyph and people search for as letters.
const LIGATURES: [&str; 7] = ["ff", "fi", "fl", "ffi", "ffl", "st", "st"];

/// Scripts written without spaces between words: a gap made by kerning or letter spacing is no word break.
fn unspaced(letter: char) -> bool {
    matches!(u32::from(letter),
        0x0e00..=0x0eff | 0x1000..=0x109f | 0x1780..=0x17ff | 0x2e80..=0x2fdf | 0x3000..=0x30ff | 0x3100..=0x312f
        | 0x31f0..=0x31ff | 0x3400..=0x4dbf | 0x4e00..=0x9fff | 0xf900..=0xfaff | 0xff00..=0xffef | 0x20000..=0x2ffff)
}

fn shift(x: f64, y: f64) -> Matrix {
    Matrix([1., 0., 0., 1., x, y])
}

impl<'a> Painter<'_, 'a> {
    pub(super) fn font(&mut self, object: &Object<'a>) -> Option<Face<'a>> {
        let id = object.reference();
        if let Some(font) = id.and_then(|r| self.fonts.get(&r)) {
            return Some(font.clone());
        }
        let values = self.file.dictionary(Some(object))?;
        let face = Rc::new(RefCell::new(Font::read(&values, self.file, &mut self.systems)?));
        if let Some(id) = id {
            Rc::make_mut(&mut self.fonts).insert(id, face.clone());
        }
        Some(face)
    }

    pub(super) fn text_operator(&mut self, word: &str, values: &[Object<'a>], resources: &Dict<'a>) {
        let n = |i| number(values, i);
        match word {
            "BT" => {
                self.text = Matrix::default();
                self.line = self.text;
            }
            "ET" => {
                if !self.text_clip.is_empty() {
                    self.state.clip = self.canvas.clip(&self.text_clip, false, &self.state.clip, &mut self.file.budget);
                    self.text_clip.clear();
                }
                self.text_points = 0;
            }
            "Tc" => self.state.spacing = n(0),
            "Tw" => self.state.word_spacing = n(0),
            "Tz" => self.state.stretch = n(0) / 100.,
            "TL" => self.state.leading = n(0),
            "Ts" => self.state.rise = n(0),
            "Tr" => self.state.mode = n(0).clamp(0., 7.) as u8,
            "Tf" => {
                self.state.size = n(1);
                let object = named(self.file, resources, "Font", values.first()).unwrap_or_else(|| {
                    Object::Dictionary(Dict::new(vec![
                        (Bytes::new(b"Subtype"), Object::Name(Bytes::new(b"Type1"))),
                        (Bytes::new(b"BaseFont"), Object::Name(Bytes::new(b"Helvetica"))),
                    ]))
                });
                self.state.font = self.font(&object);
            }
            "Td" | "TD" => {
                if word == "TD" {
                    self.state.leading = -n(1);
                }
                self.move_text(point(values, 0));
            }
            "Tm" if values.len() >= 6 => {
                self.text = transform(values);
                self.line = self.text;
            }
            "T*" => self.move_text([0., -self.state.leading]),
            "Tj" | "'" | "\"" => {
                if word == "\"" {
                    self.state.word_spacing = n(0);
                    self.state.spacing = n(1);
                }
                if word != "Tj" {
                    self.move_text([0., -self.state.leading]);
                }
                self.show(values.last().and_then(Object::string), resources);
            }
            "TJ" => {
                if let Some(Object::Array(list)) = values.last() {
                    for value in list.iter() {
                        if let Some(step) = value.number() {
                            let d = -step / 1000. * self.state.size;
                            let vertical = self.state.font.as_ref().is_some_and(|f| f.borrow().is_vertical);
                            self.text =
                                if vertical { shift(0., d) } else { shift(d * self.state.stretch, 0.) } * self.text;
                        } else {
                            self.show(value.string(), resources);
                        }
                    }
                }
            }
            _ => {}
        }
    }

    fn move_text(&mut self, [x, y]: Point) {
        self.line = shift(x, y) * self.line;
        self.text = self.line;
    }

    pub(super) fn show(&mut self, bytes: Option<&[u8]>, resources: &Dict<'a>) {
        let (Some(bytes), Some(face)) = (bytes, self.state.font.clone()) else { return };
        if self.hidden != 0 {
            return;
        }
        let (painted, vertical, matrix) = {
            let font = face.borrow();
            (font.is_painted, font.is_vertical, font.matrix)
        };
        let mut at = 0;
        let mut lines = Lines::new();
        while at < bytes.len() && self.file.budget.left() > 0 {
            let Some(letter) = face.borrow_mut().letter(bytes, &mut at, &mut self.file.budget) else { break };
            let s = &self.state;
            let size = Matrix([s.size * s.stretch, 0., 0., s.size, 0., s.rise]);
            let place = shift(-letter.origin[0], -letter.origin[1]) * size * self.text * s.matrix;
            if self.text_only {
                let scale = if painted { matrix.0[0] } else { 1. };
                self.add(&Letter { advance: letter.advance * scale, ..letter.clone() }, place);
            } else if painted {
                let procedure = face.borrow().procedure(letter.code, self.file);
                if let Some(stream) = procedure
                    && self.state.mode != 3
                    && self.depth < 12
                    && let Some(data) = self.file.data(&stream)
                {
                    let own = face.borrow().resources.clone();
                    let outer = (self.state.clone(), self.inked);
                    self.state.matrix = matrix * place;
                    self.run(data, own.as_ref().unwrap_or(resources));
                    (self.state, self.inked) = outer;
                }
            } else {
                self.glyph(&face, letter.code, place, resources, &mut lines);
            }
            let s = &self.state;
            let advance = if painted { matrix.0[0] * letter.advance } else { letter.advance };
            let step = advance * s.size + s.spacing + if letter.is_space { s.word_spacing } else { 0. };
            self.text = if vertical { shift(0., step) } else { shift(step * s.stretch, 0.) } * self.text;
        }
    }

    fn glyph(&mut self, face: &Face<'a>, code: i64, matrix: Matrix, resources: &Dict<'a>, lines: &mut Lines) {
        let mode = self.state.mode;
        let mut font = face.borrow_mut();
        let outline = font.outline(code, &mut self.file.budget);
        if outline.is_empty() {
            return;
        }
        canvas::flatten_into(outline.iter().map(|p| (p, true)), matrix, TOLERANCE, &mut self.file.budget, lines);
        let polygons = lines.contours();
        let stroke = if matches!(mode, 1 | 2 | 5 | 6) {
            self.state.matrix.inverse().map(|back| {
                let transform = matrix * back;
                outline
                    .iter()
                    .map(|p| Contour { points: p.iter().map(|&v| transform.apply(v)).collect(), closed: true })
                    .collect::<Vec<_>>()
            })
        } else {
            None
        };
        drop(font);
        if matches!(mode, 0 | 2 | 4 | 6) {
            self.fill(polygons, false, resources);
        }
        if let Some(path) = stroke {
            self.stroke(&path, self.state.matrix, resources);
        }
        if mode > 3 && self.text_points < MOST_POINTS {
            self.text_points += polygons.points().len() + polygons.len() * 4;
            self.text_clip.append(polygons);
        }
        if polygons.points().len() > 4096 {
            *lines = Lines::new();
        }
    }

    fn add(&mut self, letter: &Letter, place: Matrix) {
        let (shown, replacement) = match &mut self.actual {
            Some(actual) if actual.shown => (true, None),
            Some(actual) => {
                actual.shown = true;
                (false, Some(actual.text.clone()))
            }
            None => (false, None),
        };
        let [a, b, c, d, x, y] = place.0;
        let width = a.hypot(b).max(0.1);
        let piece = Piece {
            end: place.apply([letter.advance, 0.]),
            size: c.hypot(d).max(0.1),
            width,
            direction: [a / width, b / width],
        };
        if shown {
            self.last = Some(piece);
            return;
        }
        let Some(value) = replacement.as_deref().or(letter.text.as_deref()).filter(|s| !s.is_empty()) else { return };
        if self.units >= 1 << 20 {
            return;
        }
        let value = &*super::forms::folded(value);
        self.units += value.encode_utf16().count();
        if let Some(last) = &self.last {
            let (dx, dy) = (x - last.end[0], y - last.end[1]);
            let along = dx * last.direction[0] + dy * last.direction[1];
            let across = dy * last.direction[0] - dx * last.direction[1];
            let size = piece.size.max(last.size);
            let width = piece.width.max(last.width);
            if across.abs() > size * 0.5 || along < -width * 2. {
                if !self.string.ends_with('\n') {
                    self.string.push('\n');
                }
            } else if along > width * 0.2
                && !self.string.ends_with(' ')
                && value != " "
                && !self
                    .string
                    .chars()
                    .next_back()
                    .zip(value.chars().next())
                    .is_some_and(|(a, b)| unspaced(a) && unspaced(b))
            {
                self.string.push(' ');
            }
        }
        for ch in value.chars() {
            match ch {
                '\u{fb00}'..='\u{fb06}' => self.string.push_str(LIGATURES[ch as usize - 0xfb00]),
                _ => self.string.push(ch),
            }
        }
        self.last = Some(piece);
    }
}
