use super::nodes::{Chain, Id, Part, Run};
use super::{MAXIMUM_SIDE, Piece, Typesetter};
use crate::font::{self, Constant, Font};
use crate::numbers::{Point, least, most};

const TALLEST_ASSEMBLY: f64 = 64.0;
const MAXIMUM_REPEATS: u32 = 1 << 12;

pub(super) struct TallGlyph {
    pub pieces: Run,
    pub ascent: f64,
    pub descent: f64,
    pub width: f64,
}

pub(super) struct WideSign {
    pub signs: Id,
    pub width: f64,
    pub bottom: f64,
    pub top: f64,
}

struct Stretch {
    glyph: u16,
    from: f64,
    to: f64,
}

struct Assembly<'a> {
    parts: &'a [font::Part],
    size: f64,
    font: &'a Font,
}

struct Reach {
    smallest: f64,
    largest: f64,
    count: u32,
}

impl Assembly<'_> {
    fn points(&self, units: u16) -> f64 {
        f64::from(units) * self.size / self.font.units_per_em
    }

    fn step(&self, lower: &font::Part, upper: &font::Part) -> f64 {
        self.points(lower.advance) - least(self.points(lower.end_connector), self.points(upper.start_connector))
    }

    fn reach(&self, repeats: u32) -> Option<Reach> {
        let overlap = self.points(self.font.connector_overlap);
        let (mut offset, mut gap, mut count) = (0.0, f64::MAX, 0);
        let mut previous: Option<&font::Part> = None;
        for part in self.parts.iter().filter(|part| !part.repeats || repeats > 0) {
            let times = if part.repeats { repeats } else { 1 };
            for (lower, times) in [(previous, 1), (Some(part), times - 1)] {
                if let (Some(lower), 1..) = (lower, times) {
                    let step = self.step(lower, part);
                    offset += step * f64::from(times);
                    gap = least(gap, self.points(lower.advance) - overlap - step);
                }
            }
            count += times;
            previous = Some(part);
        }
        let smallest = offset + self.points(previous?.advance);
        Some(Reach { smallest, largest: smallest + gap * f64::from(count - 1), count })
    }

    fn reaching(&self, target: f64) -> Option<(u32, Reach)> {
        let (mut repeats, mut previous) = (0, 0.0);
        while repeats <= MAXIMUM_REPEATS {
            let mut skipped = 0.0;
            if let Some(reach) = self.reach(repeats) {
                if target <= reach.smallest || target <= reach.largest {
                    return Some((repeats, reach));
                }
                if repeats > 2 && reach.largest <= previous {
                    return None;
                }
                if repeats == 3 {
                    skipped = (target - reach.largest) / (reach.largest - previous) - 2.0;
                }
                previous = reach.largest;
            }
            repeats += 1 + skipped.clamp(0.0, MAXIMUM_REPEATS.into()) as u32;
        }
        None
    }

    fn place(&self, target: f64, mut put: impl FnMut(u16, f32)) -> Option<f64> {
        let last = self.parts.last()?;
        let (repeats, reach) = self.reaching(target)?;
        let is_stretched = target > reach.smallest;
        let gap = if is_stretched { (target - reach.smallest) as f32 / (reach.count - 1) as f32 } else { 0.0 };
        let (mut previous, mut offset, mut at) = (None, 0.0, 0.0);
        let parts = self.parts.iter().flat_map(|part| (0..if part.repeats { repeats } else { 1 }).map(move |_| part));
        for (index, part) in parts.enumerate() {
            if let Some(previous) = previous {
                offset += self.step(previous, part);
            }
            at = offset as f32 + index as f32 * gap;
            put(part.glyph, at);
            previous = Some(part);
        }
        Some(if is_stretched { f64::from(at) + self.points(last.advance) } else { reach.smallest })
    }

    fn stretched(&self, target: f64) -> Option<(Vec<Stretch>, f64)> {
        let (repeats, reach) = self.reaching(target)?;
        let missing = target - reach.smallest;
        let gap = if missing > 0.0 { missing / f64::from(reach.count - 1) } else { 0.0 };
        let (mut previous, mut at) = (None, 0.0);
        let mut stretches = Vec::with_capacity(self.parts.len());
        for part in self.parts.iter().filter(|part| !part.repeats || repeats > 0) {
            if let Some(previous) = previous {
                at += self.step(previous, part) + gap;
            }
            let from = at;
            if part.repeats {
                at += f64::from(repeats - 1) * (self.step(part, part) + gap);
            }
            stretches.push(Stretch { glyph: part.glyph, from, to: at });
            previous = Some(part);
        }
        let length = at + self.points(previous?.advance);
        Some((stretches, if missing > 0.0 { target } else { length }))
    }
}

impl Typesetter<'_> {
    pub(super) fn sign(&mut self, pieces: Run, size: f64, shift: f64, sizes: [f64; 3]) -> Id {
        let [ascent, descent, width] = sizes;
        let part = Part::Sign { pieces, size_stretch_shift: self.nodes.keep([size, 1.0, shift]) };
        self.nodes.add(part, [ascent - shift, descent + shift, width])
    }

    pub(super) fn single_piece(&mut self, glyph: u16) -> Run {
        let start = self.pieces.len() as u32;
        self.pieces.push(Piece { glyph, up: 0.0 });
        Run { start, end: start + 1 }
    }

    pub(super) fn delimiter(&mut self, character: char, height: f64, size: f64) -> Id {
        let glyph = self.tall_glyph(self.font.glyph_of(character), height, size);
        let shift = 0.5 * (glyph.ascent - glyph.descent) - self.units(Constant::AxisHeight, size);
        self.sign(glyph.pieces, size, shift, [glyph.ascent, glyph.descent, glyph.width])
    }

    pub(super) fn tall_glyph(&mut self, base: u16, height: f64, size: f64) -> TallGlyph {
        let (mut glyph, mut ascent, mut descent, mut width) = (base, 0.0, 0.0, 0.0);
        for variant in self.font.taller_or_same(&base) {
            let (advance, bounds) = self.metrics(*variant, size);
            (glyph, ascent, descent, width) = (*variant, bounds.ascent(), bounds.descent(), advance);
            if ascent + descent >= height {
                break;
            }
        }
        if ascent + descent < height
            && let Some(assembled) = self.assembled(base, height, size)
        {
            return assembled;
        }
        TallGlyph { pieces: self.single_piece(glyph), ascent, descent, width }
    }

    fn assembled(&mut self, glyph: u16, height: f64, size: f64) -> Option<TallGlyph> {
        let target = Some(height).filter(|height| height.is_finite())?;
        let target = least(target, size * TALLEST_ASSEMBLY);
        let assembly = Assembly { parts: self.font.parts(glyph), size, font: self.font };
        let start = self.pieces.len() as u32;
        let ascent = assembly.place(target, |glyph, up| self.pieces.push(Piece { glyph, up }))?;
        let width = self.metrics(self.pieces[start as usize].glyph, size).0;
        Some(TallGlyph { pieces: Run { start, end: self.pieces.len() as u32 }, ascent, descent: 0.0, width })
    }

    pub(super) fn wide_sign(&mut self, base: u16, width: f64, size: f64) -> WideSign {
        let (parts, width) = self.wide_parts(base, width, size);
        let mut signs = Chain::default();
        let (mut bottom, mut top) = (f64::MAX, f64::MIN);
        for Stretch { glyph, from, to } in parts {
            let (advance, bounds) = self.metrics(glyph, size);
            (bottom, top) = (least(bottom, bounds.y), most(top, bounds.top()));
            let stretch = if bounds.width > 0.0 { 1.0 + (to - from) / bounds.width } else { 1.0 };
            let pieces = self.single_piece(glyph);
            let size_stretch_shift = self.nodes.keep([size, stretch, 0.0]);
            let part = Part::Sign { pieces, size_stretch_shift };
            let sign = self.nodes.add(part, [bounds.top(), -bounds.y, to - from + advance]);
            self.nodes.append(&mut signs, sign, Point { x: from + bounds.x * (1.0 - stretch), y: 0.0 });
        }
        let signs = self.nodes.list(signs);
        self.nodes[signs].width = width;
        WideSign { signs, width, bottom, top }
    }

    fn wide_parts(&self, base: u16, width: f64, size: f64) -> (Vec<Stretch>, f64) {
        let variants = self.font.wider_or_same(&base);
        let advance = |glyph: u16| self.metrics(glyph, size).0;
        let width = most(width, advance(base));
        let fitting = variants.iter().find(|variant| advance(**variant) >= width);
        let single = fitting.or(variants.last()).copied().unwrap_or(base);
        let assembly = Assembly { parts: self.font.wide_parts(base), size, font: self.font };
        let assembled = if fitting == Some(&base) { None } else { assembly.stretched(least(width, MAXIMUM_SIDE)) };
        match assembled {
            Some((parts, length)) if fitting.is_none_or(|glyph| length < advance(*glyph)) => (parts, length),
            _ => (vec![Stretch { glyph: single, from: 0.0, to: 0.0 }], advance(single)),
        }
    }
}
