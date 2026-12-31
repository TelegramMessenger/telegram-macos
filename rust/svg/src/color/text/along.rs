use super::{Letter, Look, Painter, Spot};
use crate::color::painter::TOLERANCE;
use crate::color::words::Name;
use crate::memory::Memory;
use crate::number::{Reach, number, pixels};
use crate::scan::trimmed;
use path_raster::Point;

struct Segment {
    start: f64,
    end: f64,
    origin: Point,
    direction: Point,
}

impl Segment {
    fn point(&self, distance: f64) -> Point {
        [0, 1].map(|axis| self.origin[axis] + self.direction[axis] * (distance - self.start))
    }
}

impl Painter<'_> {
    pub(super) fn follow_path(
        &mut self,
        index: usize,
        letters: &mut [Letter],
        looks: &[Look],
        drops: &[f32],
        spot: &Spot<'_>,
    ) -> Option<[f32; 2]> {
        let path = self.tree.link(index)?;
        let data = self.tree.attribute(path, Name::D)?;
        let budget = &mut self.canvas.budget;
        if !budget.allows(self.tree.elements()[path].cost as usize + letters.len() * 32) {
            return None;
        }
        let declarations = self.tree.declarations(path, |cost| budget.allows(cost))?;
        let mut look = Look::PLAIN;
        look.read(self.tree, &declarations, spot.view);
        let bytes = data.len().saturating_mul(128).clamp(1 << 17, 1 << 21).min(budget.free_bytes());
        let room = bytes / 2 / (2 * (size_of::<Segment>() + size_of::<Point>() + 32));
        if room == 0 {
            budget.refuse();
            return None;
        }
        let _hold = budget.hold(bytes)?;
        self.outline.restart(Memory::of(bytes / 2));
        self.outline.trace::<true>(data, &look.own.matrix.unwrap_or(crate::matrix::Matrix::IDENTITY)).ok()?;
        self.flatten::<true>(TOLERANCE / spot.matrix.scale().max(1.0), 16, room);
        if self.canvas.budget.is_full() {
            return None;
        }

        let mut length = 0.0;
        let mut segments = Vec::new();
        for line in self.lines.iter() {
            let points = line.points;
            let edges = points.windows(2).map(|pair| [pair[0], pair[1]]);
            let closing = line.is_closed.then(|| [points[points.len() - 1], points[0]]);
            for [origin, to] in edges.chain(closing) {
                let [dx, dy] = [to[0] - origin[0], to[1] - origin[1]];
                let step = dx.hypot(dy);
                if step > 0.0 && (length + step).is_finite() {
                    segments.push(Segment {
                        start: length,
                        end: length + step,
                        origin,
                        direction: [dx / step, dy / step],
                    });
                    length += step;
                }
            }
        }
        let first = letters.first()?;
        let start = trimmed(self.tree.attribute(index, Name::StartOffset).unwrap_or_default()).1;
        let offset = if let Some(percent) = start.strip_suffix(b"%") {
            number(percent) * length / 100.0
        } else {
            let units = self.declared_path_length(path).filter(|value| *value > 0.0);
            let offset = f64::from(pixels(start, looks[first.look].font_size, Reach::NONE));
            offset * units.map_or(1.0, |units| length / f64::from(units))
        };
        let mut subpaths = self.lines.iter();
        let is_closed = subpaths.next().is_some_and(|line| line.is_closed) && subpaths.next().is_none();
        let first_look = looks[first.look].letters;
        let anchor = f64::from(if first_look.is_right_to_left { 1.0 - first_look.anchor } else { first_look.anchor });
        let segment_at = |distance| {
            if !(0.0..=length).contains(&distance) {
                return None;
            }
            segments.get(segments.partition_point(|segment| segment.end < distance))
        };
        for letter in letters {
            let half = f64::from(letter.advance) / 2.0;
            let mut distance = offset + f64::from(letter.place[0]) + half;
            if is_closed {
                if !(offset - length * anchor..offset + length * (1.0 - anchor)).contains(&distance) {
                    letter.font = None;
                    continue;
                }
                distance = distance.rem_euclid(length);
            }
            let Some(segment) = segment_at(distance) else {
                letter.font = None;
                continue;
            };
            let [x, y] = segment.point(distance - half);
            let normal = f64::from(letter.place[1] + drops[letter.look]);
            let [dx, dy] = segment.direction;
            letter.place = [(x - dy * normal) as f32, (y + dx * normal) as f32];
            let turn = if letter.turn.is_nan() { 0.0 } else { letter.turn };
            letter.turn = turn + dy.atan2(dx).to_degrees() as f32;
        }
        let end = if is_closed { offset.rem_euclid(length) } else { length };
        Some(segment_at(end)?.point(end).map(|coordinate| coordinate as f32))
    }
}
