use super::Typesetter;
use super::line::Line;
use super::nodes::{Chain, Id, Node, Part};
use crate::font::Constant;
use crate::formula::{Delimiter, DelimiterSize, List};
use crate::numbers::{Point, most};

impl Typesetter<'_> {
    pub(super) fn inner(&mut self, list: List, sides: [Delimiter; 2], height: DelimiterSize, line: Line) -> Id {
        let size = self.style_size(line);
        let (content, height) = match height.ems() {
            Some(ems) => (None, size * ems),
            None => {
                let content = self.line_or_empty(list, line);
                let axis = self.units(Constant::AxisHeight, size);
                let Node { ascent, descent, .. } = self.nodes[content];
                let reach = most(ascent - axis, descent + axis);
                (Some(content), most((reach / 500.0) * 901.0, 2.0 * reach - 5.0))
            }
        };
        let padding = size / 18.0 * 2.0;
        let [left, right] = sides.map(|side| side.character().map(|side| self.delimiter(side, height, size)));
        let mut chain = Chain::default();
        let mut at = Point::default();
        if let Some(left) = left {
            self.nodes.append(&mut chain, left, at);
            at.x += self.nodes[left].width;
            at.x += padding;
        }
        if let Some(content) = content {
            self.nodes.append(&mut chain, content, at);
            at.x += self.nodes[content].width;
        }
        if let Some(right) = right {
            at.x += padding;
            self.nodes.append(&mut chain, right, at);
        }
        self.nodes.list(chain)
    }

    pub(super) fn underline(&mut self, list: List, line: Line) -> Id {
        use Constant::*;
        let size = self.style_size(line);
        let inner = self.line_or_empty(list, line);
        let Node { ascent, descent, width, .. } = self.nodes[inner];
        let [gap, thickness, space] = [UnderbarVerticalGap, UnderbarRuleThickness, UnderbarExtraDescender]
            .map(|constant| self.units(constant, size));
        let shift_thickness = self.nodes.keep([-(descent + gap), thickness]);
        self.nodes.add(Part::Ruled { inner, shift_thickness }, [ascent, descent + gap + thickness + space, width])
    }

    pub(super) fn overline(&mut self, list: List, line: Line) -> Id {
        use Constant::*;
        let size = self.style_size(line);
        let inner = self.line_or_empty(list, line);
        let Node { ascent, descent, width, .. } = self.nodes[inner];
        let shift = ascent + self.units(OverbarVerticalGap, size);
        let above = shift + self.units(OverbarRuleThickness, size) + self.units(OverbarExtraAscender, size);
        let shift_thickness = self.nodes.keep([shift, self.units(UnderbarRuleThickness, size)]);
        self.nodes.add(Part::Ruled { inner, shift_thickness }, [above, descent, width])
    }

    pub(super) fn boxed(&mut self, list: List, line: Line) -> Id {
        let size = self.style_size(line);
        let inner = self.line_or_empty(list, line);
        let Node { ascent, descent, width, .. } = self.nodes[inner];
        let padding = size * 0.3;
        let thickness = self.units(Constant::UnderbarRuleThickness, size);
        let sizes = [ascent + padding + thickness, descent + padding + thickness, width + 2.0 * (padding + thickness)];
        let padding_thickness = self.nodes.keep([padding, thickness]);
        self.nodes.add(Part::Boxed { inner, padding_thickness }, sizes)
    }
}
