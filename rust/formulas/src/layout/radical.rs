use super::Typesetter;
use super::line::Line;
use super::nodes::{Id, Node, Part};
use crate::font::Constant;
use crate::formula::{LineStyle, List};
use crate::numbers::{Point, least, most};

impl Typesetter<'_> {
    pub(super) fn radical(&mut self, index: usize, radicand: List, degree: Option<List>, line: Line) -> Id {
        use Constant::*;
        let size = self.style_size(line);
        let radicand = self.line_or_empty(radicand, line);
        let Node { ascent, descent, width, .. } = self.nodes[radicand];
        let gap = if line.style == LineStyle::Display { RadicalDisplayStyleVerticalGap } else { RadicalVerticalGap };
        let [mut gap, thickness, mut kern] =
            [gap, RadicalRuleThickness, RadicalExtraAscender].map(|constant| self.units(constant, size));
        let height = ascent + descent + gap + thickness;
        let sign = self.tall_glyph(self.font.glyph_of('\u{221A}'), height, size);
        let excess = sign.descent + sign.ascent - height;
        if excess > 0.0 {
            gap += excess / 2.0;
        }
        let top = thickness + gap + ascent;
        let shift = -(top - sign.ascent);
        let sign = self.sign(sign.pieces, size, shift, [sign.ascent, sign.descent, sign.width]);
        let Node { ascent: sign_ascent, descent: sign_descent, width: sign_width, .. } = self.nodes[sign];
        let (mut above, below) = (top + kern, most(sign_ascent + sign_descent - top, descent));
        let degree = degree.and_then(|degree| self.degree(index, degree, line));
        let mut shift = 0.0;
        if let Some(degree) = degree {
            let before = self.units(RadicalKernBeforeDegree, line.size);
            let after = self.units(RadicalKernAfterDegree, line.size);
            shift = before + self.nodes[degree].width + after;
            let raise = self.font.degree_raise * (above - below);
            self.nodes[degree].at = Point { x: before - least(0.0, shift), y: raise };
            shift = most(0.0, shift);
            let higher = most(above, raise + self.nodes[degree].ascent);
            kern += higher - above;
            above = higher;
        }
        let shift_kern_thickness = self.nodes.keep([shift, kern, thickness]);
        let part = Part::Radical { radicand, sign, degree, shift_kern_thickness };
        self.nodes.add(part, [above, below, shift + sign_width + width])
    }

    fn degree(&mut self, index: usize, degree: List, line: Line) -> Option<Id> {
        if let Some(known) = self.degrees.get(&index) {
            return *known;
        }
        let degree = self.line(degree, Line { is_final: true, ..self.smaller(line, LineStyle::ScriptOfScript) });
        self.degrees.insert(index, degree);
        degree
    }
}
