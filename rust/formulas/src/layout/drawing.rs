use super::nodes::{Id, Node, Part};
use super::{Drawing, MAXIMUM_AREA, MAXIMUM_SIDE, Shape, TextPlace, Typesetter};
use crate::numbers::{Point, least, most};

impl Typesetter<'_> {
    pub(super) fn draw(&self, root: Id) -> Option<Drawing> {
        let Node { width, ascent, descent, .. } = self.nodes[root];
        self.ink.set([0.0, width, ascent + descent, 0.0]);
        let drawing = self.draw_sized(root, [width, ascent, descent], 0.0)?;
        let [left, right, top, bottom] = self.ink.get();
        if left >= 0.0 && right <= width && top <= ascent + descent && bottom >= 0.0 {
            return Some(drawing);
        }
        let grown = [right - left, most(ascent, top - descent), most(descent, descent - bottom)];
        self.draw_sized(root, grown, -left)
    }

    fn draw_sized(&self, root: Id, [width, ascent, descent]: [f64; 3], start: f64) -> Option<Drawing> {
        let canvas = [width, ascent + descent].map(|side| most(1.0, side.ceil()));
        let fits = canvas.iter().all(|side| side.is_finite() && *side <= MAXIMUM_SIDE);
        if self.is_full() || !fits || canvas[0] * canvas[1] > MAXIMUM_AREA {
            return None;
        }
        let shapes = Vec::with_capacity(self.nodes.shapes());
        let mut drawing = Drawing { width, ascent, descent, canvas, shapes, text_places: Vec::new() };
        self.draw_node(root, Point::default(), Point { x: start, y: descent }, &mut drawing);
        Some(drawing)
    }

    fn draw_node(&self, id: Id, origin: Point, at: Point, drawing: &mut Drawing) {
        let nodes = &self.nodes;
        let Node { part, ascent, descent, width, .. } = nodes[id];
        let centered = |inner: Id| (width - nodes[inner].width) / 2.0;
        match part {
            Part::List { first } => {
                let origin = origin.moved(at, 0.0, 0.0);
                for id in nodes.ids(first) {
                    self.draw_node(id, origin, nodes[id].at, drawing);
                }
            }
            Part::Text { text, first_letter, size } => {
                let count = self.formula.text[text.start as usize..text.end as usize].chars().count() as u32;
                let letters = first_letter..first_letter + count;
                let [size] = nodes.kept(size);
                drawing.text_places.push(TextPlace { list: origin, in_list: at });
                let at = Point { x: origin.x + at.x, y: origin.y + at.y };
                drawing.shapes.push(Shape::Text { text: text.range(), letters, size, at });
            }
            Part::Sign { pieces, size_stretch_shift } => {
                let [size, stretch, shift] = nodes.kept(size_stretch_shift);
                let at = origin.moved(at, 0.0, -shift);
                drawing.shapes.push(Shape::Sign { pieces: pieces.range(), size, stretch, at });
            }
            Part::Fraction { numerator, denominator, up_down_axis_thickness } => {
                let [up, down, axis, thickness] = nodes.kept(up_down_axis_thickness);
                let above = Point { x: at.x + centered(numerator), y: at.y + up };
                let below = Point { x: at.x + centered(denominator), y: at.y - down };
                self.draw_node(numerator, origin, above, drawing);
                self.draw_node(denominator, origin, below, drawing);
                if thickness > 0.0 {
                    let (from, to) = (origin.moved(at, 0.0, axis), origin.moved(at, width, axis));
                    drawing.shapes.push(Shape::Line { from, to, thickness, has_round_ends: false });
                }
            }
            Part::Radical { radicand, sign, degree, shift_kern_thickness } => {
                let [shift, kern, thickness] = nodes.kept(shift_kern_thickness);
                let start = shift + nodes[sign].width;
                self.draw_node(radicand, origin, Point { x: at.x + shift + nodes[sign].width, y: at.y }, drawing);
                if let Some(degree) = degree {
                    self.draw_node(degree, origin.moved(at, 0.0, 0.0), nodes[degree].at, drawing);
                }
                self.draw_node(sign, origin.moved(at, shift, 0.0), nodes[sign].at, drawing);
                let from = origin.moved(at, start, ascent - kern - thickness / 2.0);
                let to = Point { x: from.x + nodes[radicand].width, y: from.y };
                drawing.shapes.push(Shape::Line { from, to, thickness, has_round_ends: true });
            }
            Part::Limits { nucleus, upper, lower, shift_and_gaps } => {
                let [shift, upper_gap, lower_gap] = nodes.kept(shift_and_gaps);
                if let Some(upper) = upper {
                    let y = at.y + nodes[nucleus].ascent + upper_gap + nodes[upper].descent;
                    self.draw_node(upper, origin, Point { x: at.x + shift + centered(upper), y }, drawing);
                }
                if let Some(lower) = lower {
                    let y = at.y - nodes[nucleus].descent - lower_gap - nodes[lower].ascent;
                    self.draw_node(lower, origin, Point { x: at.x - shift + centered(lower), y }, drawing);
                }
                self.draw_node(nucleus, origin, Point { x: at.x + centered(nucleus), y: at.y }, drawing);
            }
            Part::Shifted { inner, shift } => {
                let [shift] = nodes.kept(shift);
                let at = Point { x: at.x + shift, y: at.y };
                let start = origin.moved(at, 0.0, 0.0);
                let [left, right, top, bottom] = self.ink.get();
                let Node { width, ascent, descent, .. } = nodes[inner];
                self.ink.set([
                    least(left, start.x),
                    most(right, start.x + width),
                    most(top, start.y + ascent),
                    least(bottom, start.y - descent),
                ]);
                self.draw_node(inner, origin, at, drawing);
            }
            Part::Ruled { inner, shift_thickness } => {
                let [shift, thickness] = nodes.kept(shift_thickness);
                self.draw_node(inner, origin, at, drawing);
                let (from, to) = (origin.moved(at, 0.0, shift), origin.moved(at, nodes[inner].width, shift));
                drawing.shapes.push(Shape::Line { from, to, thickness, has_round_ends: false });
            }
            Part::Boxed { inner, padding_thickness } => {
                let [padding, thickness] = nodes.kept(padding_thickness);
                self.draw_node(inner, origin, Point { x: at.x + padding + thickness, y: at.y }, drawing);
                let half = thickness / 2.0;
                let (left, right, bottom, top) = (half, width - half, half - descent, ascent - half);
                let corners = [(left, bottom), (right, bottom), (right, top), (left, top), (left, bottom)]
                    .map(|(x, y)| origin.moved(at, x, y));
                for side in corners.windows(2) {
                    drawing.shapes.push(Shape::Line { from: side[0], to: side[1], thickness, has_round_ends: false });
                }
            }
            Part::Accented { inner, mark } => {
                self.draw_node(inner, origin, at, drawing);
                self.draw_node(mark, origin.moved(at, 0.0, 0.0), nodes[mark].at, drawing);
            }
            Part::Rule { thickness } => {
                let [thickness] = nodes.kept(thickness);
                let (from, to) = (origin.moved(at, 0.0, 0.0), origin.moved(at, width, 0.0));
                drawing.shapes.push(Shape::Line { from, to, thickness, has_round_ends: false });
            }
            Part::Bar { middle_thickness } => {
                let [middle, thickness] = nodes.kept(middle_thickness);
                let (from, to) = (origin.moved(at, 0.0, middle), origin.moved(at, width, middle));
                drawing.shapes.push(Shape::Line { from, to, thickness, has_round_ends: false });
            }
            Part::Crossed { inner, rises, falls, thickness } => {
                let [thickness] = nodes.kept(thickness);
                self.draw_node(inner, origin, at, drawing);
                let half = thickness / 2.0;
                let (left, right, bottom, top) = (half, width - half, half - descent, ascent - half);
                for (is_drawn, start, end) in [(rises, bottom, top), (falls, top, bottom)] {
                    if is_drawn {
                        let (from, to) = (origin.moved(at, left, start), origin.moved(at, right, end));
                        drawing.shapes.push(Shape::Line { from, to, thickness, has_round_ends: true });
                    }
                }
            }
        }
    }
}
