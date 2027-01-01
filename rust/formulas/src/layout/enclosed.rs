use super::Typesetter;
use super::line::Line;
use super::nodes::{Chain, Id, Node, Part};
use crate::font::Constant;
use crate::formula::{Delimiter, DelimiterSize, List};
use crate::numbers::{Point, least, most};

impl Typesetter<'_> {
    pub(super) fn inner(&mut self, list: List, sides: [Delimiter; 2], height: DelimiterSize, line: Line) -> Id {
        let size = self.style_size(line);
        let padding = size / 18.0 * 2.0;
        let (content, height) = match height.ems() {
            Some(ems) => (None, size * ems),
            None => {
                let first_middle = self.middles.len();
                let content = self.line_or_empty(list, line);
                let axis = self.units(Constant::AxisHeight, size);
                let Node { ascent, descent, .. } = self.nodes[content];
                let reach = most(ascent - axis, descent + axis);
                let height = most((reach / 500.0) * 901.0, 2.0 * reach - 5.0);
                if self.middles.len() > first_middle {
                    self.place_middles(content, first_middle, height, padding, size);
                }
                (Some(content), height)
            }
        };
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

    fn place_middles(&mut self, content: Id, first: usize, height: f64, padding: f64, size: f64) {
        let Part::List { first: child } = self.nodes[content].part else { return };
        let mut middles = self.middles.split_off(first).into_iter().peekable();
        let (mut next, mut shift) = (child, 0.0);
        while let Some(id) = next {
            self.nodes[id].at.x += shift;
            if let Some((_, character)) = middles.next_if(|(middle, _)| *middle == id) {
                let delimiter = self.delimiter(character, height, size);
                let Node { ascent, descent, width, .. } = self.nodes[delimiter];
                let node = &mut self.nodes[id];
                node.part = Part::List { first: Some(delimiter) };
                node.at.x += padding;
                (node.ascent, node.descent, node.width) = (ascent, descent, width);
                shift += width + 2.0 * padding;
            }
            next = self.nodes[id].next;
        }
        let [ascent, descent, width] = self.nodes.measured(child);
        let node = &mut self.nodes[content];
        (node.ascent, node.descent, node.width) = (ascent, descent, width);
    }

    pub(super) fn bar(&mut self, lengths: [i16; 3], scaled_size: u16) -> Id {
        let em = if scaled_size == 0 { self.em } else { self.em * f64::from(scaled_size) / 1000.0 };
        let [width, height, raise] = lengths.map(|length| f64::from(length) / 16.0 * (em / 18.0));
        let is_drawn = width > 0.0 && height > 0.0;
        let height = most(0.0, height);
        let (ascent, descent) = (most(0.0, raise + height), most(0.0, -raise));
        if !is_drawn {
            let empty = self.nodes.empty_list();
            let node = &mut self.nodes[empty];
            (node.ascent, node.descent, node.width) = (ascent, descent, width);
            return empty;
        }
        let middle_thickness = self.nodes.keep([raise + height / 2.0, height]);
        self.nodes.add(Part::Bar { middle_thickness }, [ascent, descent, width])
    }

    pub(super) fn brace(&mut self, list: List, is_above: bool, line: Line) -> Id {
        let size = self.style_size(line);
        let inner = self.line_or_empty(list, line);
        let Node { ascent, descent, width, .. } = self.nodes[inner];
        let glyph = self.font.glyph_of(if is_above { '\u{23DE}' } else { '\u{23DF}' });
        let (pieces, length) = self.wide_pieces(glyph, width, size);
        let (mut bottom, mut top) = (f64::MAX, f64::MIN);
        for (glyph, _) in &pieces {
            let bounds = self.metrics(*glyph, size).1;
            (bottom, top) = (least(bottom, bounds.y), most(top, bounds.top()));
        }
        let gap = self.units(Constant::OverbarVerticalGap, size);
        let y = if is_above { ascent + gap - bottom } else { -(descent + gap) - top };
        let whole = most(width, length);
        let mut chain = Chain::default();
        self.nodes.append(&mut chain, inner, Point { x: (whole - width) / 2.0, y: 0.0 });
        for (glyph, along) in pieces {
            let (advance, bounds) = self.metrics(glyph, size);
            let pieces = self.single_piece(glyph);
            let piece = self.sign(pieces, size, 0.0, [bounds.top(), -bounds.y, advance]);
            self.nodes.append(&mut chain, piece, Point { x: (whole - length) / 2.0 + along, y });
        }
        self.nodes.list(chain)
    }

    pub(super) fn phantom(&mut self, list: List, has_width: bool, has_height: bool, line: Line) -> Id {
        let inner = self.line_or_empty(list, line);
        let Node { ascent, descent, width, .. } = self.nodes[inner];
        let kept = |is_kept: bool, length: f64| if is_kept { length } else { 0.0 };
        let sizes = [kept(has_height, ascent), kept(has_height, descent), kept(has_width, width)];
        self.nodes.add(Part::List { first: None }, sizes)
    }

    pub(super) fn resized(&mut self, list: List, left_halves: u8, is_kept: [bool; 3], line: Line) -> Id {
        let inner = self.line_or_empty(list, line);
        let Node { ascent, descent, width, .. } = self.nodes[inner];
        let shift = self.nodes.keep([-width * f64::from(left_halves) / 2.0]);
        let kept = |is_kept: bool, length: f64| if is_kept { length } else { 0.0 };
        let sizes = [kept(is_kept[0], ascent), kept(is_kept[1], descent), kept(is_kept[2], width)];
        self.nodes.add(Part::Shifted { inner, shift }, sizes)
    }

    pub(super) fn crossed(&mut self, list: List, rises: bool, falls: bool, line: Line) -> Id {
        let size = self.style_size(line);
        let inner = self.line_or_empty(list, line);
        let Node { ascent, descent, width, .. } = self.nodes[inner];
        if width <= 0.0 {
            return inner;
        }
        let thickness = self.units(Constant::UnderbarRuleThickness, size);
        let margin = 2.0 * thickness;
        let kept = self.nodes.keep([thickness]);
        self.nodes
            .add(Part::Crossed { inner, rises, falls, thickness: kept }, [ascent + margin, descent + margin, width])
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
