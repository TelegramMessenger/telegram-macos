use super::Typesetter;
use super::line::Line;
use super::nodes::{Chain, Id, Part};
use crate::font::Constant;
use crate::formula::{Brackets, LineStyle};
use crate::numbers::{Point, most};

impl Typesetter<'_> {
    pub(super) fn fraction(&mut self, parts: [Id; 2], has_rule: bool, brackets: Brackets, line: Line) -> Id {
        use Constant::*;
        let size = self.style_size(line);
        let is_display = line.style == LineStyle::Display;
        let [numerator, denominator] = parts;
        let [above, below] = parts.map(|part| self.nodes[part]);
        let [up, down] = match (has_rule, is_display) {
            (true, true) => [FractionNumeratorDisplayStyleShiftUp, FractionDenominatorDisplayStyleShiftDown],
            (true, false) => [FractionNumeratorShiftUp, FractionDenominatorShiftDown],
            (false, true) => [StackTopDisplayStyleShiftUp, StackBottomDisplayStyleShiftDown],
            (false, false) => [StackTopShiftUp, StackBottomShiftDown],
        };
        let [mut up, mut down, axis] = [up, down, AxisHeight].map(|constant| self.units(constant, size));
        let mut thickness = 0.0;
        if has_rule {
            thickness = self.units(FractionRuleThickness, size);
            let gaps = match is_display {
                true => [FractionNumDisplayStyleGapMin, FractionDenomDisplayStyleGapMin],
                false => [FractionNumeratorGapMin, FractionDenominatorGapMin],
            };
            let [smallest_above, smallest_below] = gaps.map(|gap| self.units(gap, size));
            let gap_above = (up - above.descent) - (axis + thickness / 2.0);
            let gap_below = (axis - thickness / 2.0) - (below.ascent - down);
            if gap_above < smallest_above {
                up += smallest_above - gap_above;
            }
            if gap_below < smallest_below {
                down += smallest_below - gap_below;
            }
        } else {
            let gap = (up - above.descent) - (below.ascent - down);
            let smallest = self.units(if is_display { StackDisplayStyleGapMin } else { StackGapMin }, size) * 1.5;
            if gap < smallest {
                up += (smallest - gap) / 2.0;
                down += (smallest - gap) / 2.0;
            }
        }
        let up_down_axis_thickness = self.nodes.keep([up, down, axis, thickness]);
        let part = Part::Fraction { numerator, denominator, up_down_axis_thickness };
        let sizes = [above.ascent + up, below.descent + down, most(above.width, below.width)];
        let fraction = self.nodes.add(part, sizes);
        match brackets.characters() {
            Some(brackets) => {
                self.bracketed(fraction, brackets, if is_display { 2.39 * size } else { 1.01 * size }, size)
            }
            None => fraction,
        }
    }

    fn bracketed(&mut self, fraction: Id, (left, right): (char, char), height: f64, size: f64) -> Id {
        let left = self.delimiter(left, height, size);
        let right = self.delimiter(right, height, size);
        let mut chain = Chain::default();
        let mut at = Point::default();
        for part in [left, fraction, right] {
            self.nodes.append(&mut chain, part, at);
            at.x += self.nodes[part].width;
        }
        self.nodes.list(chain)
    }
}
