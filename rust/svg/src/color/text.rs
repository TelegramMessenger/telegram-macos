use super::budget::Budget;
use super::letters::{Baseline, Family};
use super::look::Look;
use super::painter::{DEPTH, Painter, Part, Spot};
use super::region::Rect;
use super::unicode::{compose_pair, is_default_ignorable, is_mark};
use super::words::{Kind, Name};
use crate::bounds::Bounds;
use crate::line;
use crate::matrix::Matrix;
use crate::memory::Memory;
use crate::number::{Reach, larger, pixels, smaller, starts_number};
use crate::scan::{byte, is_separator};
use std::collections::{HashMap, HashSet};
use std::hash::{Hash, Hasher};
use std::ops::Range;
use std::rc::Rc;
use std::sync::Arc;

#[cfg(test)]
thread_local! {
    static SPAN_CHILD_VISITS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

struct KeptDashes(Arc<[f64]>);

impl PartialEq for KeptDashes {
    fn eq(&self, other: &Self) -> bool {
        self.0.len() == other.0.len() && self.0.iter().zip(other.0.iter()).all(|(a, b)| a.to_bits() == b.to_bits())
    }
}

impl Eq for KeptDashes {}

impl Hash for KeptDashes {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.0.len().hash(state);
        for &value in &*self.0 {
            value.to_bits().hash(state);
        }
    }
}

fn share_dashes(dashes: &mut HashSet<KeptDashes>, look: &mut Look, inherited: Option<&Arc<[f64]>>) {
    let Some(current) = &mut look.dashes else {
        return;
    };
    if inherited.is_some_and(|parent| Arc::ptr_eq(current, parent)) {
        return;
    }
    if let Some(kept) = dashes.get(&KeptDashes(Arc::clone(current))) {
        *current = Arc::clone(&kept.0);
    } else {
        dashes.insert(KeptDashes(Arc::clone(current)));
    }
}

const MOST_LETTERS: usize = 1 << 17;
const LETTERS_OF_A_RUN: usize = 256;
const WORK_OF_A_SPAN: usize = 64;
const MOST_OUTLINES: usize = 4096;

const SHAPED: [(u32, u32); 12] = [
    (0x0590, 0x109F),
    (0x1780, 0x18AF),
    (0x1900, 0x1CFF),
    (0x202A, 0x202E),
    (0x2066, 0x2069),
    (0xA800, 0xA82F),
    (0xA840, 0xA95F),
    (0xA980, 0xABFF),
    (0xFB1D, 0xFDFF),
    (0xFE70, 0xFEFE),
    (0x10800, 0x11FFF),
    (0x1E800, 0x1EFFF),
];

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct FontStyle {
    pub family: Family,
    pub is_bold: bool,
    pub is_italic: bool,
}

impl FontStyle {
    pub const fn new(family: Family, is_bold: bool, is_italic: bool) -> Self {
        Self { family, is_bold, is_italic }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct FontMetrics {
    pub is_italic: bool,
    pub ascent: f32,
    pub descent: f32,
    pub x_height: f32,
}

pub trait FontFace {
    fn metrics(&self) -> FontMetrics;
    fn glyph(&self, scalar: char) -> Option<u32>;
    fn advance(&self, glyph: u32) -> f32;
    fn kerning(&self, first: u32, second: u32) -> f32;
    fn outline(&self, glyph: u32) -> Vec<Vec<[f32; 2]>>;
}

pub trait FontReader {
    fn fonts(&self, style: FontStyle) -> Vec<Box<dyn FontFace + '_>>;
}

struct KeptOutline {
    contours: Vec<Vec<[f32; 2]>>,
}

pub(super) struct TypeCase<'a> {
    reader: Option<&'a dyn FontReader>,
    known: HashMap<FontStyle, Range<usize>>,
    faces: Vec<(FontMetrics, Box<dyn FontFace + 'a>)>,
    outlines: HashMap<(usize, u32, bool), Rc<KeptOutline>>,
}

impl<'a> TypeCase<'a> {
    pub fn new(reader: Option<&'a dyn FontReader>) -> Self {
        Self { reader, known: HashMap::new(), faces: Vec::new(), outlines: HashMap::new() }
    }

    pub fn has_reader(&self) -> bool {
        self.reader.is_some()
    }

    fn fonts(&mut self, style: FontStyle) -> Range<usize> {
        if let Some(range) = self.known.get(&style) {
            return range.clone();
        }
        let start = self.faces.len();
        if let Some(reader) = self.reader {
            for face in reader.fonts(style) {
                let metrics = face.metrics();
                self.faces.push((metrics, face));
            }
        }
        let range = start..self.faces.len();
        self.known.insert(style, range.clone());
        range
    }

    fn first_metrics(&mut self, style: FontStyle) -> Option<FontMetrics> {
        let range = self.fonts(style);
        self.faces[range].first().map(|(metrics, _)| *metrics)
    }

    fn find_glyph(&mut self, style: FontStyle, scalar: char) -> Option<(usize, u32)> {
        let range = self.fonts(style);
        for index in range {
            if let Some(glyph) = self.faces[index].1.glyph(scalar) {
                return Some((index, glyph));
            }
        }
        None
    }

    fn metrics(&self, font: usize) -> FontMetrics {
        self.faces[font].0
    }

    fn advance(&self, font: usize, glyph: u32) -> f32 {
        self.faces[font].1.advance(glyph)
    }

    fn kerning(&self, font: usize, first: u32, second: u32) -> f32 {
        self.faces[font].1.kerning(first, second)
    }

    fn outline(&mut self, font: usize, glyph: u32, is_italic: bool) -> Rc<KeptOutline> {
        let key = (font, glyph, is_italic);
        if let Some(kept) = self.outlines.get(&key) {
            return Rc::clone(kept);
        }
        let (metrics, face) = &self.faces[font];
        let slant: f32 = if is_italic && !metrics.is_italic { 0.25 } else { 0.0 };
        let contours = face
            .outline(glyph)
            .into_iter()
            .filter(|contour| contour.len() > 3 && contour.len() % 3 == 1)
            .map(|mut contour| {
                if slant != 0.0 {
                    for point in &mut contour {
                        point[0] += point[1] * slant;
                    }
                }
                contour
            })
            .collect();
        let kept = Rc::new(KeptOutline { contours });
        if self.outlines.len() >= MOST_OUTLINES {
            self.outlines.clear();
        }
        self.outlines.insert(key, Rc::clone(&kept));
        kept
    }
}

impl Default for TypeCase<'_> {
    fn default() -> Self {
        Self::new(None)
    }
}

struct Letter {
    scalar: char,
    look: usize,
    place: [f32; 2],
    move_by: [f32; 2],
    turn: f32,
    font: Option<usize>,
    glyph: Option<u32>,
    advance: f32,
    gap: f32,
    stretch: f32,
}

impl Letter {
    fn new(scalar: char, look: usize) -> Self {
        Self {
            scalar,
            look,
            place: [f32::NAN; 2],
            move_by: [0.0; 2],
            turn: f32::NAN,
            font: None,
            glyph: None,
            advance: 0.0,
            gap: 0.0,
            stretch: 1.0,
        }
    }
}

struct LengthAdjust {
    letters: Range<usize>,
    size: f32,
    scales: bool,
}

pub(super) struct Line {
    letters: Vec<Letter>,
    looks: Vec<Look>,
    drops: Vec<f32>,
    fades: Vec<f32>,
    lengths: Vec<LengthAdjust>,
    is_after_space: bool,
    is_left_out: bool,
    bounds: Option<Bounds>,
}

impl Line {
    fn new() -> Self {
        Self {
            letters: Vec::new(),
            looks: Vec::new(),
            drops: Vec::new(),
            fades: Vec::new(),
            lengths: Vec::new(),
            is_after_space: true,
            is_left_out: false,
            bounds: None,
        }
    }
}

struct OpenSpan {
    index: usize,
    look: usize,
    start: usize,
    rise: f32,
    alignment: Option<Baseline>,
    children: Vec<usize>,
    next: usize,
}

fn is_shaped(code: u32) -> bool {
    SHAPED.iter().any(|&(low, high)| (low..=high).contains(&code))
}

fn baseline_drop(baseline: Baseline, font: FontMetrics) -> f32 {
    match baseline {
        Baseline::Alphabetic => 0.0,
        Baseline::Middle => font.x_height / 2.0,
        Baseline::Central => (font.ascent - font.descent) / 2.0,
        Baseline::Hanging => font.ascent * 0.8,
        Baseline::Top => font.ascent,
        Baseline::Bottom => -font.descent,
        Baseline::Mathematical => font.ascent / 2.0,
    }
}

fn shift_rise(shift: Option<&[u8]>, font: FontMetrics, size: f32) -> f32 {
    let Some(value) = shift else {
        return 0.0;
    };
    if value.eq_ignore_ascii_case(b"super") {
        (font.ascent + font.descent) / 2.0 * size
    } else if value.eq_ignore_ascii_case(b"sub") {
        -(font.ascent + font.descent) / 2.0 * size
    } else if starts_number(byte(value, 0)) {
        pixels(value, size, Reach::of(size))
    } else {
        0.0
    }
}

fn style_of(look: &Look) -> FontStyle {
    FontStyle::new(look.letters.family, look.letters.is_bold, look.letters.is_italic)
}

fn list_lengths(value: &[u8], count: usize, size: f32, whole: f32, budget: &mut Budget) -> Vec<f32> {
    if !budget.allows(value.len() / 4) || count == 0 {
        return Vec::new();
    }
    value
        .split(|&b| is_separator(b))
        .filter(|part| !part.is_empty())
        .take(count)
        .take_while(|part| starts_number(byte(part, 0)))
        .map(|part| pixels(part, size, Reach::of(whole)))
        .collect()
}

impl<'a> Painter<'a> {
    #[inline(never)]
    pub(super) fn build_line(&mut self, spot: &Spot<'a>) -> Option<Line> {
        if !self.canvas.budget.has_room_aside() || spot.depth == 0 {
            return None;
        }
        let root = self.path[spot.depth - 1];
        let mut line = Line::new();
        self.gather_text(root, spot, &mut line);
        if let Some(last) = line.letters.last()
            && last.scalar == ' '
            && !line.looks[last.look].letters.keeps_spaces
        {
            line.letters.pop();
        }
        if line.letters.is_empty() || line.is_left_out {
            return None;
        }
        self.shape_text(&mut line);
        self.place_text(&mut line);
        line.bounds.is_some().then_some(line)
    }

    fn gather_text(&mut self, root: usize, spot: &Spot<'a>, line: &mut Line) {
        let mut open = Vec::new();
        let mut dashes = HashSet::new();
        let mut root_look = spot.look.clone();
        share_dashes(&mut dashes, &mut root_look, None);
        if let Some(first) = self.open_span(root, root_look, 1.0, None, spot.depth, line) {
            open.push(first);
        }
        while let Some(outer) = open.last_mut() {
            if outer.next >= outer.children.len() || line.is_left_out {
                let done = open.pop().expect("open span");
                self.place_span(&done, spot, line);
                if line.letters.len() == done.start && done.look + 1 == line.looks.len() {
                    line.looks.pop();
                    line.fades.pop();
                    line.drops.pop();
                }
                continue;
            }
            let child = outer.children[outer.next];
            outer.next += 1;
            let outer_look = outer.look;
            let outer_rise = outer.rise;
            let outer_alignment = outer.alignment;
            let kind = self.kind(child);
            if kind == Kind::Characters {
                let text = self.tree.text_of(child);
                self.add_text(text, outer_look, line);
            } else if matches!(kind, Kind::Tspan | Kind::Anchor) {
                let Some(declarations) = self.tree.declarations(child, |cost| self.canvas.budget.allows(cost)) else {
                    return;
                };
                let mut look = line.looks[outer_look].clone();
                look.read(self.tree, &declarations, spot.view);
                if look.own.is_shown {
                    share_dashes(&mut dashes, &mut look, line.looks[outer_look].dashes.as_ref());
                    let fade = line.fades[outer_look] * look.own.opacity;
                    let depth = spot.depth + open.len();
                    let parent_info = Some((outer_rise, outer_alignment));
                    if let Some(inner) = self.open_span(child, look, fade, parent_info, depth, line) {
                        open.push(inner);
                    }
                }
            }
        }
    }

    fn open_span(
        &mut self,
        index: usize,
        look: Look,
        fade: f32,
        outer: Option<(f32, Option<Baseline>)>,
        depth: usize,
        line: &mut Line,
    ) -> Option<OpenSpan> {
        if depth >= DEPTH || look.letters.is_vertical || !self.canvas.budget.allows(WORK_OF_A_SPAN) {
            line.is_left_out = true;
            return None;
        }
        let mut children = Vec::new();
        for child in self.tree.children(index) {
            #[cfg(test)]
            SPAN_CHILD_VISITS.with(|count| count.set(count.get() + 1));
            if !self.canvas.budget.allows(1) {
                line.is_left_out = true;
                return None;
            }
            children.push(child);
        }
        let alignment = look.letters.alignment.or_else(|| outer.and_then(|(_, alignment)| alignment));
        let font = self.fonts.first_metrics(style_of(&look));
        let shift = look.letters.shift.map(|span| self.tree.text(span));
        let rise = outer.map_or(0.0, |(rise, _)| rise)
            + font.map_or(0.0, |metrics| shift_rise(shift, metrics, look.font_size));
        let drop = font.map_or(0.0, |metrics| baseline_drop(alignment.unwrap_or(look.letters.baseline), metrics))
            * look.font_size
            - rise;
        let look_index = line.looks.len();
        line.looks.push(look);
        line.fades.push(fade);
        line.drops.push(drop);
        Some(OpenSpan { index, look: look_index, start: line.letters.len(), rise, alignment, children, next: 0 })
    }

    fn place_span(&mut self, span: &OpenSpan, spot: &Spot<'a>, line: &mut Line) {
        let start = span.start;
        let end = line.letters.len();
        let count = end - start;
        let size = line.looks[span.look].font_size;
        let index = span.index;
        let mut list = |name: Name, whole: f32| -> Vec<f32> {
            let Some(value) = self.tree.attribute(index, name) else {
                return Vec::new();
            };
            list_lengths(value, count, size, whole, &mut self.canvas.budget)
        };
        for (axis, (place_name, move_name)) in [(Name::X, Name::Dx), (Name::Y, Name::Dy)].into_iter().enumerate() {
            for (offset, value) in list(place_name, spot.view[axis]).into_iter().enumerate() {
                let letter = &mut line.letters[start + offset];
                if letter.place[axis].is_nan() {
                    letter.place[axis] = value;
                }
            }
            for (offset, value) in list(move_name, spot.view[axis]).into_iter().enumerate() {
                let letter = &mut line.letters[start + offset];
                if letter.move_by[axis] == 0.0 {
                    letter.move_by[axis] = value;
                }
            }
        }
        let turns = list(Name::Rotate, 0.0);
        if let Some(&last) = turns.last() {
            for offset in 0..count {
                let letter = &mut line.letters[start + offset];
                if letter.turn.is_nan() {
                    letter.turn = turns.get(offset).copied().unwrap_or(last);
                }
            }
        }
        if let Some(&target_size) = list(Name::TextLength, spot.view[0]).first()
            && target_size >= 0.0
        {
            let scales = self
                .tree
                .attribute(index, Name::LengthAdjust)
                .is_some_and(|value| value.eq_ignore_ascii_case(b"spacingandglyphs"));
            line.lengths.push(LengthAdjust { letters: start..end, size: target_size, scales });
        }
    }

    fn add_text(&mut self, text: &[u8], look: usize, line: &mut Line) {
        if !self.canvas.budget.allows(1 + text.len() / 16) {
            return;
        }
        let keeps_spaces = line.looks[look].letters.keeps_spaces;
        for chunk in text.utf8_chunks() {
            for scalar in chunk.valid().chars() {
                if !self.push_scalar(scalar, look, keeps_spaces, line) {
                    return;
                }
            }
            if !chunk.invalid().is_empty() && !self.push_scalar('\u{FFFD}', look, keeps_spaces, line) {
                return;
            }
        }
    }

    fn push_scalar(&mut self, scalar: char, look: usize, keeps_spaces: bool, line: &mut Line) -> bool {
        let is_space = matches!(scalar, ' ' | '\t' | '\n' | '\r');
        if is_space && !keeps_spaces && line.is_after_space {
            return true;
        }
        if line.letters.len() >= MOST_LETTERS || !self.canvas.budget.allows(16) || is_shaped(u32::from(scalar)) {
            line.is_left_out = true;
            return false;
        }
        line.letters.push(Letter::new(if is_space { ' ' } else { scalar }, look));
        line.is_after_space = is_space && !keeps_spaces;
        true
    }

    fn shape_text(&mut self, line: &mut Line) {
        let mut last = 0;
        for index in 0..line.letters.len() {
            let scalar = line.letters[index].scalar;
            let look_index = line.letters[index].look;
            if is_default_ignorable(scalar) {
                continue;
            }
            let mark = is_mark(scalar);
            let style = style_of(&line.looks[look_index]);
            let font_size = line.looks[look_index].font_size;
            if index > 0 && mark && line.letters[last].glyph.is_some() {
                let base = line.letters[last].scalar;
                if let Some(whole) = compose_pair(base, scalar)
                    && let Some((font, glyph)) = self.fonts.find_glyph(style, whole)
                {
                    line.letters[last].scalar = whole;
                    line.letters[last].font = Some(font);
                    line.letters[last].glyph = Some(glyph);
                    continue;
                }
            }
            if let Some((font, glyph)) = self.fonts.find_glyph(style, scalar) {
                line.letters[index].font = Some(font);
                line.letters[index].glyph = Some(glyph);
                line.letters[index].advance = self.fonts.advance(font, glyph) * font_size;
            } else {
                let width = if mark {
                    0.0
                } else if scalar.is_whitespace() {
                    0.25
                } else {
                    1.0
                };
                line.letters[index].advance = width * font_size;
            }
            if !mark {
                last = index;
            }
        }
        for index in 0..line.letters.len() {
            let scalar = line.letters[index].scalar;
            let look_index = line.letters[index].look;
            let letters_look = line.looks[look_index].letters;
            let font_size = line.looks[look_index].font_size;
            if line.letters[index].advance > 0.0 {
                let word = if matches!(scalar, ' ' | '\u{A0}') { letters_look.word_spacing } else { 0.0 };
                line.letters[index].advance += letters_look.spacing + word;
            }
            if index + 1 < line.letters.len()
                && let (Some(font), Some(glyph)) = (line.letters[index].font, line.letters[index].glyph)
            {
                let next = &line.letters[index + 1];
                if next.font == Some(font)
                    && next.place[0].is_nan()
                    && line.looks[next.look].font_size == font_size
                    && let Some(next_glyph) = next.glyph
                {
                    line.letters[index].advance += self.fonts.kerning(font, glyph, next_glyph) * font_size;
                }
            }
        }
        let total = line.letters.len();
        for adjust in &line.lengths {
            if !self.canvas.budget.allows(adjust.letters.len()) {
                continue;
            }
            let start = adjust.letters.start.min(total);
            let end = adjust.letters.end.min(total);
            let natural = (start..end).fold(0.0_f32, |sum, index| {
                sum + line.letters[index].advance + if index > start { line.letters[index].move_by[0] } else { 0.0 }
            });
            if natural.is_nan() || natural <= 0.0 {
                continue;
            }
            let count = end - start;
            for index in start..end {
                if adjust.scales {
                    line.letters[index].advance *= adjust.size / natural;
                    line.letters[index].stretch *= adjust.size / natural;
                } else if count > 1 {
                    line.letters[index].gap += (adjust.size - natural) / (count - 1) as f32;
                }
            }
        }
    }

    fn place_text(&mut self, line: &mut Line) {
        let mut pen = [0.0_f32; 2];
        let mut start = 0;
        let mut low = f32::INFINITY;
        let mut high = f32::NEG_INFINITY;
        let anchor_run =
            |letters: &mut [Letter], looks: &[Look], start: &mut usize, end: usize, low: &mut f32, high: &mut f32| {
                if *start < end {
                    let style = looks[letters[*start].look].letters;
                    let anchor = if style.is_right_to_left { 1.0 - style.anchor } else { style.anchor };
                    let shift = letters[*start].place[0] - *low - (*high - *low) * anchor;
                    if shift != 0.0 && shift.is_finite() {
                        for letter in &mut letters[*start..end] {
                            letter.place[0] += shift;
                        }
                    }
                    (*start, *low, *high) = (end, f32::INFINITY, f32::NEG_INFINITY);
                }
            };
        let count = line.letters.len();
        for index in 0..count {
            let place = line.letters[index].place;
            if !place[0].is_nan() || !place[1].is_nan() {
                anchor_run(&mut line.letters, &line.looks, &mut start, index, &mut low, &mut high);
            }
            for axis in 0..2 {
                if !place[axis].is_nan() {
                    pen[axis] = place[axis];
                }
            }
            let move_by = line.letters[index].move_by;
            pen[0] += move_by[0];
            pen[1] += move_by[1];
            line.letters[index].place = pen;
            pen[0] += line.letters[index].advance;
            low = smaller(low, smaller(line.letters[index].place[0], pen[0]));
            high = larger(high, larger(line.letters[index].place[0], pen[0]));
            pen[0] += line.letters[index].gap;
        }
        anchor_run(&mut line.letters, &line.looks, &mut start, count, &mut low, &mut high);
        self.frame_text(line);
    }

    fn frame_text(&self, line: &mut Line) {
        let mut low = [f32::INFINITY; 2];
        let mut high = [f32::NEG_INFINITY; 2];
        for letter in &mut line.letters {
            letter.place[1] += line.drops[letter.look];
            let size = line.looks[letter.look].font_size;
            let Some(font) = letter.font else {
                continue;
            };
            if !letter.place[0].is_finite() || !letter.place[1].is_finite() || size.is_nan() || size <= 0.0 {
                letter.font = None;
                continue;
            }
            let metrics = self.fonts.metrics(font);
            for corner in [[0.0, -metrics.ascent * size], [letter.advance, metrics.descent * size]] {
                let point = [letter.place[0] + corner[0], letter.place[1] + corner[1]];
                low = [smaller(low[0], point[0]), smaller(low[1], point[1])];
                high = [larger(high[0], point[0]), larger(high[1], point[1])];
            }
        }
        if low[0] <= high[0] {
            line.bounds = Some(Bounds { left: low[0], top: low[1], right: high[0], bottom: high[1] });
        }
    }

    pub(super) fn text_bounds(&mut self, spot: &Spot<'a>) -> Option<Bounds> {
        let line = self.build_line(spot)?;
        let bounds = line.bounds?;
        if !self.canvas.budget.allows(20) {
            return None;
        }
        let rect = Rect::around(Rect::from(bounds).corners().map(|point| spot.matrix.point(point)));
        Some(Bounds {
            left: rect.low[0] as f32,
            top: rect.low[1] as f32,
            right: rect.high[0] as f32,
            bottom: rect.high[1] as f32,
        })
    }

    pub(super) fn text_filter_bounds(&mut self, spot: &Spot<'a>) -> Option<Rect> {
        let line = self.build_line(spot)?;
        let bounds = line.bounds?;
        let reach = line.looks.iter().fold(0.0_f32, |most, look| {
            let stroke = if look.stroke.is_some_and(|paint| !paint.is_none()) {
                2.0 * look.width * look.miter_limit
            } else {
                0.0
            };
            larger(most, 2.0 * look.font_size + stroke)
        });
        let grown = Rect::from(bounds).grown(f64::from(reach));
        let around = Rect::around(grown.corners().map(|point| spot.matrix.point(point)));
        let is_finite = (around.low[0] + around.high[0] + around.low[1] + around.high[1]).is_finite();
        Some(if is_finite { around } else { Rect::EVERYTHING })
    }

    pub(super) fn paint_letters(&mut self, part: &Part<'a>) {
        let Some(line) = part.line.clone() else {
            return;
        };
        self.kept.paints_aside = true;
        let mut next = 0;
        while next < line.letters.len() && self.canvas.budget.has_room_aside() {
            let own = line.letters[next].look;
            let mut run = part.spot.clone();
            run.look = line.looks[own].clone();
            if !run.is_clip {
                run.opacity = part.spot.opacity * line.fades[own];
            }
            let inks = self.inks_for_look(&run.look, run.is_clip);
            self.fill_run_outline(&line, &mut next, &run);
            self.paint_inks(&run, &inks, line.bounds, false, 2);
        }
    }

    fn fill_run_outline(&mut self, line: &Line, next: &mut usize, spot: &Spot<'a>) {
        let own = line.letters[*next].look;
        let look = &spot.look;
        let size = look.font_size;
        let reach = 2.0 * size + 2.0 * look.width * look.miter_limit;
        self.outline.restart(Memory::of(0));
        let mut count = 0;
        while *next < line.letters.len() && line.letters[*next].look == own && count < LETTERS_OF_A_RUN {
            let letter = &line.letters[*next];
            *next += 1;
            let (Some(font), Some(glyph)) = (letter.font, letter.glyph) else {
                continue;
            };
            if !look.is_visible {
                continue;
            }
            let place = letter.place;
            let end = [place[0] + letter.advance, place[1]];
            let low = [f64::from(smaller(place[0], end[0]) - reach), f64::from(smaller(place[1], end[1]) - reach)];
            let high = [f64::from(larger(place[0], end[0]) + reach), f64::from(larger(place[1], end[1]) + reach)];
            let corners = Rect { low, high }.corners().map(|point| spot.matrix.point(point));
            let [_, _, [width, height], _] = self.canvas.corners();
            let is_near = corners.iter().any(|point| point[0] >= 0.0)
                && corners.iter().any(|point| point[1] >= 0.0)
                && corners.iter().any(|point| point[0] <= width)
                && corners.iter().any(|point| point[1] <= height);
            if !is_near {
                continue;
            }
            count += 1;
            let turn = if letter.turn.is_nan() { Matrix::IDENTITY } else { Matrix::rotation(letter.turn) };
            let kept = self.fonts.outline(font, glyph, look.letters.is_italic);
            let stretch = letter.stretch;
            for contour in &kept.contours {
                let start = self.outline.points.len();
                self.outline.points.reserve(contour.len() * 2);
                for &[px, py] in contour {
                    let (x, y) = turn.point(px * size * stretch, -py * size);
                    self.outline.points.push(place[0] + x);
                    self.outline.points.push(place[1] + y);
                }
                let end = self.outline.points.len();
                self.outline.paths.push(line::Path { points: start..end, joints: 0..0, is_closed: true });
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::color::budget::Limits;
    use crate::color::canvas::Canvas;
    use crate::color::tree::Tree;
    use std::sync::Arc;

    struct OneFont;
    impl FontFace for OneFont {
        fn metrics(&self) -> FontMetrics {
            FontMetrics { is_italic: false, ascent: 1.0, descent: 0.5, x_height: 0.5 }
        }
        fn glyph(&self, s: char) -> Option<u32> {
            Some(u32::from(s))
        }
        fn advance(&self, _: u32) -> f32 {
            1.0
        }
        fn kerning(&self, _: u32, _: u32) -> f32 {
            0.0
        }
        fn outline(&self, _: u32) -> Vec<Vec<[f32; 2]>> {
            Vec::new()
        }
    }
    struct OneFonts;
    impl FontReader for OneFonts {
        fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            vec![Box::new(OneFont)]
        }
    }

    #[test]
    fn empty_spans_discard_styles_and_share_dashes() {
        let doc = format!(
            r#"<svg viewBox="0 0 8 4"><style>.d{{stroke-dasharray:1 2 3}}</style><text y="1">{}<tspan class="d">a</tspan><tspan class="d">b</tspan></text></svg>"#,
            r#"<tspan class="d"/>"#.repeat(100)
        );
        let tree = Tree::read(doc.into_bytes()).unwrap();
        let canvas = Canvas::new([8.0, 4.0], Limits::PICTURE).unwrap();
        let mut painter = Painter::for_test(&tree, canvas, &OneFonts);
        let root = Spot::new(Look::PLAIN, super::super::affine::Affine::IDENTITY, [8.0, 4.0]);
        let svg_spot = painter.enter(0, &root).unwrap();
        let text_idx = painter.children(&svg_spot)[0];
        let text_spot = painter.enter(text_idx, &svg_spot).unwrap();
        let line = painter.build_line(&text_spot).unwrap();
        let shared = Arc::ptr_eq(line.looks[1].dashes.as_ref().unwrap(), line.looks[2].dashes.as_ref().unwrap());
        assert_eq!((line.looks.len(), shared), (3, true));

        let visits_of = |doc: String, work: usize| {
            let tree = Tree::read(doc.into_bytes()).unwrap();
            let canvas = Canvas::new([8.0, 4.0], Limits { work, bytes: 1 << 20 }).unwrap();
            let mut painter = Painter::for_test(&tree, canvas, &OneFonts);
            let root = Spot::new(Look::PLAIN, super::super::affine::Affine::IDENTITY, [8.0, 4.0]);
            SPAN_CHILD_VISITS.with(|count| count.set(0));
            painter.paint(0, &root);
            SPAN_CHILD_VISITS.with(|count| count.get())
        };
        let many = "<tspan/>".repeat(5000);
        assert_eq!(
            visits_of(format!(r#"<svg viewBox="0 0 8 4"><text writing-mode="tb">{many}</text></svg>"#), 1 << 20),
            0
        );
        assert_eq!(
            visits_of(
                format!(r#"<svg viewBox="0 0 8 4">{}<text>{many}</text>{}</svg>"#, "<g>".repeat(62), "</g>".repeat(62)),
                1 << 20
            ),
            0
        );
        let visits = visits_of(format!(r#"<svg viewBox="0 0 8 4"><text>{many}</text></svg>"#), 1000);
        assert!(visits > 0 && visits < 750, "visits={visits}");
    }
}
