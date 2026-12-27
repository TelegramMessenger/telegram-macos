use super::Typesetter;
use super::line::Line;
use super::nodes::{Id, Node, Part};
use crate::font::Constant;
use crate::formula::{Atom, Content, Kind, List, Mark};
use crate::numbers::{Point, least, most};

const NO_GLYPH: u16 = 0;

struct Letter {
    atom: usize,
    glyph: u16,
}

impl Typesetter<'_> {
    pub(super) fn accent(&mut self, index: usize, mark: Mark, list: List, line: Line) -> Id {
        let Some(mut base) = self.line(list, line) else { return self.nodes.empty_list() };
        let letter = self.only_letter(list);
        let accent = self.accent_mark(mark, list, base, letter.as_ref(), self.style_size(line));
        let Atom { superscript, subscript, .. } = self.formula.atoms[index];
        if let (Some(letter), true) = (letter, self.formula.atoms[index].has_scripts()) {
            (self.formula.atoms[letter.atom].superscript, self.formula.atoms[letter.atom].subscript) =
                (superscript, subscript);
            (self.formula.atoms[index].superscript, self.formula.atoms[index].subscript) = (None, None);
            base = self.line(list, line).unwrap_or(base);
        }
        let Node { ascent, descent, width, .. } = self.nodes[base];
        let above = most(ascent, self.nodes[accent].at.y + self.nodes[accent].ascent);
        self.nodes.add(Part::Accented { inner: base, mark: accent }, [above, descent, width])
    }

    fn only_letter(&self, list: List) -> Option<Letter> {
        let index = list.first()?;
        let atom = &self.formula.atoms[index];
        if !atom.rest.is_empty() || atom.has_scripts() {
            return None;
        }
        let glyph = match atom.content {
            Content::Accent { mark, .. } => self.font.glyph_of(mark.character()),
            Content::Text(span) | Content::Operator { name: span, .. } if self.is_one_letter(span) => {
                self.font.glyph_of_cluster(&self.formula.text[span.range()])
            }
            _ => return None,
        };
        Some(Letter { atom: index, glyph })
    }

    fn accent_mark(&mut self, mark: Mark, list: List, base: Id, letter: Option<&Letter>, size: f64) -> Id {
        let Node { ascent, width, .. } = self.nodes[base];
        let height = ascent - least(ascent, self.units(Constant::AccentBaseHeight, size));
        let arrow = |typesetter: &mut Self, character: char| {
            let glyph = typesetter.font.glyph_of(character);
            typesetter.stretched(glyph, width * 1.1, size / 6.0, base, size)
        };
        match mark {
            Mark::Vector => {
                let accent = self.wide_glyph(self.font.glyph_of('\u{20D7}'), 1.0, size, true);
                self.nodes[accent].at = Point { x: (width - self.nodes[accent].width) / 2.0, y: height };
                accent
            }
            Mark::WideHat | Mark::WideTilde => {
                self.stretched(NO_GLYPH, width * self.wide_accent_factor(list), size / 10.0, base, size)
            }
            Mark::LeftArrow => arrow(self, '\u{2190}'),
            Mark::RightArrow => arrow(self, '\u{2192}'),
            Mark::BothArrow => arrow(self, '\u{2194}'),
            _ => {
                let accent = self.wide_glyph(self.font.glyph_of(mark.character()), width, size, false);
                let center = letter.map_or(width / 2.0, |letter| self.top_accent(letter.glyph, size));
                let own = self.first_glyph(accent).map_or(0.0, |glyph| self.top_accent(glyph, size));
                self.nodes[accent].at = Point { x: center - own, y: height };
                accent
            }
        }
    }

    pub(super) fn top_accent(&self, glyph: u16, size: f64) -> f64 {
        match self.font.glyph(glyph).top_accent {
            Some(value) => self.points(value.into(), size),
            None => self.metrics(glyph, size).0 / 2.0,
        }
    }

    fn wide_accent_factor(&self, list: List) -> f64 {
        let atoms = std::iter::successors(list.first(), |index| self.formula.atoms[*index].rest.first());
        let lengths = atoms.map(|index| match self.formula.atoms[index].kind {
            Kind::Fraction | Kind::Radical | Kind::LargeOperator => 2,
            _ => 1,
        });
        match lengths.take(7).sum() {
            ..3 => 1.0,
            3 | 4 => 1.5,
            5 | 6 => 2.0,
            _ => 2.5,
        }
    }

    fn wide_glyph(&mut self, glyph: u16, longest: f64, size: f64, is_vector: bool) -> Id {
        let variants = self.font.wider_or_same(&glyph);
        let fits = |variant: &&u16| self.metrics(**variant, size).1.right() <= longest;
        let mut selected = variants.iter().take_while(fits).last().copied().unwrap_or(variants[0]);
        let (mut advance, mut bounds) = self.metrics(selected, size);
        let (mut ascent, mut descent) = (bounds.ascent(), bounds.descent());
        if let (true, Some(visible)) = (is_vector && advance == 0.0, self.font.wider(selected).get(1)) {
            selected = *visible;
            (advance, bounds) = self.metrics(selected, size);
            (ascent, descent) = (bounds.top(), -bounds.y);
        }
        let pieces = self.single_piece(selected);
        let id = self.sign(pieces, size, 0.0, [ascent, descent, advance]);
        self.nodes[id].at.y = bounds.y;
        id
    }

    fn stretched(&mut self, glyph: u16, longest: f64, padding: f64, base: Id, size: f64) -> Id {
        let Node { ascent, width, .. } = self.nodes[base];
        let gap = self.units(Constant::UpperLimitGapMin, size);
        let id = self.wide_glyph(glyph, longest, size, false);
        let Node { part, width: own, .. } = self.nodes[id];
        if let (true, Part::Sign { size_stretch_shift, .. }) = (own < width, part) {
            self.nodes.change(size_stretch_shift, [size, (width + padding) / own, 0.0]);
            self.nodes[id].width = width + padding;
        } else {
            self.nodes[id].at.x = (width - own) / 2.0;
        }
        self.nodes[id].at.y = ascent + gap - most(0.0, self.nodes[id].at.y);
        id
    }
}
