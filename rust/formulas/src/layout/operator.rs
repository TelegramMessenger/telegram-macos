use super::Typesetter;
use super::line::Line;
use super::nodes::{Id, Node, Part};
use crate::font::Constant;
use crate::formula::{Content, LineStyle, List, Span};
use crate::numbers::most;

impl Typesetter<'_> {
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
        if takes_limits { self.limits(index, nucleus, correction, line) } else { nucleus }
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
        if !limits || !atom.has_scripts() {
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
