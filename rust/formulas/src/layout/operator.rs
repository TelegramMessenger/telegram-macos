use super::Typesetter;
use super::line::Line;
use super::nodes::{Chain, Id, Node, Part};
use crate::font::Constant;
use crate::formula::{Content, LineStyle, List, Span};
use crate::numbers::{Point, least, most};

impl Typesetter<'_> {
    pub(super) fn arrow(&mut self, index: usize, character: char, minimum: u16, line: Line) -> Id {
        let [upper, lower] = self.scripts(index, line);
        (self.formula.atoms[index].superscript, self.formula.atoms[index].subscript) = (None, None);
        let size = self.style_size(line);
        let label = [upper, lower].into_iter().flatten().map(|id| self.nodes[id].width).fold(0.0, most);
        let target = most(size * f64::from(minimum) / 1000.0, label + 0.6 * size);
        let (pieces, shaft_width) = self.wide_pieces(self.font.glyph_of(character), target, size);
        let mut shaft = Chain::default();
        let (mut top, mut bottom) = (f64::MIN, f64::MAX);
        for (glyph, x) in pieces {
            let (advance, bounds) = self.metrics(glyph, size);
            top = most(top, bounds.top());
            bottom = least(bottom, bounds.y);
            let piece = self.single_piece(glyph);
            let sign = self.sign(piece, size, 0.0, [bounds.top(), -bounds.y, advance]);
            self.nodes.append(&mut shaft, sign, Point { x, y: 0.0 });
        }
        let shaft = self.nodes.list(shaft);
        let axis = self.units(Constant::AxisHeight, size);
        let center = axis - (top + bottom) / 2.0;
        let side = size / 18.0 * 5.0;
        let gap = size / 18.0 * 2.0;
        let width = most(shaft_width, label);
        let mut chain = Chain::default();
        if let Some(upper) = upper {
            let Node { width: label, descent, .. } = self.nodes[upper];
            let at = Point { x: side + (width - label) / 2.0, y: center + top + gap + descent };
            self.nodes.append(&mut chain, upper, at);
        }
        if let Some(lower) = lower {
            let Node { width: label, ascent, .. } = self.nodes[lower];
            let at = Point { x: side + (width - label) / 2.0, y: center + bottom - gap - ascent };
            self.nodes.append(&mut chain, lower, at);
        }
        self.nodes.append(&mut chain, shaft, Point { x: side + (width - shaft_width) / 2.0, y: center });
        let result = self.nodes.list(chain);
        self.nodes[result].width = 2.0 * side + width;
        result
    }

    pub(super) fn stack(&mut self, index: usize, base: List, spacing: i8, line: Line) -> Option<Id> {
        let base = self.line(base, line)?;
        self.nodes[base].width += self.style_size(line) / 18.0 * f64::from(spacing);
        Some(self.limits(index, base, 0.0, line))
    }

    pub(super) fn operator(&mut self, index: usize, name: Span, line: Line) -> Id {
        let size = self.style_size(line);
        let takes_limits = matches!(line.style, LineStyle::Display | LineStyle::Text);
        let (nucleus, correction) = if self.is_one_letter(name) {
            let mut glyph = self.font.glyph_of_cluster(&self.formula.text[name.range()]);
            if glyph != 0 && takes_limits {
                glyph = self.larger(glyph, line.style == LineStyle::Display);
            }
            let (advance, bounds) = self.metrics(glyph, size);
            let shift = 0.5 * (bounds.ascent() - bounds.descent()) - self.units(Constant::AxisHeight, size);
            let pieces = self.single_piece(glyph);
            let nucleus = self.sign(pieces, size, shift, [bounds.ascent(), bounds.descent(), advance]);
            (nucleus, self.italic_correction(glyph, size))
        } else {
            (self.text_node(name, size).0, 0.0)
        };
        self.limits(index, nucleus, correction, line)
    }

    pub(super) fn larger(&self, glyph: u16, is_display: bool) -> u16 {
        let variants = self.font.taller(glyph);
        let count = variants.len();
        let larger = match count {
            _ if !is_display => variants.iter().find(|variant| **variant != glyph),
            ..3 => variants.last(),
            _ => variants.get((count - 2).min((count as f64 * 0.6) as usize)),
        };
        larger.copied().unwrap_or(glyph)
    }

    fn limits(&mut self, index: usize, nucleus: Id, correction: f64, line: Line) -> Id {
        use Constant::*;
        let atom = self.formula.atoms[index];
        let (Content::Operator { limits, .. } | Content::Stack { limits, .. }) = atom.content else { return nucleus };
        if !limits.stack_in(line.style) || !atom.has_scripts() {
            return nucleus;
        }
        let limits = self.scripts(index, line);
        (self.formula.atoms[index].superscript, self.formula.atoms[index].subscript) = (None, None);
        let size = self.style_size(line);
        let Node { mut ascent, mut descent, mut width, .. } = self.nodes[nucleus];
        let [upper, lower] = limits;
        let [above, below] = limits.map(|limit| limit.map(|limit| self.nodes[limit]));
        for limit in [above, below] {
            width = most(width, limit.map_or(0.0, |limit| limit.width));
        }
        let (mut upper_gap, mut lower_gap) = (0.0, 0.0);
        if let Some(above) = above {
            let rise = self.units(UpperLimitBaselineRiseMin, size) - above.descent;
            upper_gap = most(self.units(UpperLimitGapMin, size), rise);
            ascent = ascent + above.ascent + upper_gap + above.descent;
        }
        if let Some(below) = below {
            let drop = self.units(LowerLimitBaselineDropMin, size) - below.ascent;
            lower_gap = most(self.units(LowerLimitGapMin, size), drop);
            descent = descent + lower_gap + below.descent + below.ascent;
        }
        let shift_and_gaps = self.nodes.keep([correction / 2.0, upper_gap, lower_gap]);
        self.nodes.add(Part::Limits { nucleus, upper, lower, shift_and_gaps }, [ascent, descent, width])
    }
}
