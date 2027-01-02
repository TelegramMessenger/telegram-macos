use super::affine::Affine;
use super::frame::Frame;
use super::look::Look;
use super::paint::{Ink, Paint};
use super::painter::{DEPTH, Painter, Spot};
use super::tree::Tree;
use super::words::{Kind, Name};
use crate::bounds::Bounds;
use crate::line::Lines;
use crate::matrix::Matrix;
use crate::number::{Reach, next_number, number, pixels, starts_number};
use crate::scan::{byte, starts_in_any_case};
use std::f32::consts::PI;
use std::rc::Rc;

const WORK_OF_A_MARKER: usize = 1 << 9;

#[derive(Clone)]
pub(super) struct Context<'a> {
    user: Spot<'a>,
    bounds: Option<Bounds>,
}

impl Spot<'_> {
    pub(super) fn move_window(&mut self, window: Affine) {
        self.window = self.window.map(|corners| corners.map(|point| window.point(point)));
        let mut next = &mut self.context;
        while let Some(context) = next {
            let user = &mut Rc::make_mut(context).user;
            user.matrix = user.matrix.followed_by(&window);
            user.window = user.window.map(|corners| corners.map(|point| window.point(point)));
            next = &mut user.context;
        }
    }
}

pub(super) struct Source<'a, 's> {
    pub paint: Paint,
    pub spot: &'s Spot<'a>,
    context: Option<&'s Context<'a>>,
    bounds: Option<Bounds>,
}

impl Source<'_, '_> {
    pub fn bounds(&self, painter: &Painter) -> Option<Bounds> {
        if let Some(bounds) = self.bounds {
            return Some(bounds);
        }
        self.context.map_or_else(|| painter.bounds_of_outline(), |context| context.bounds)
    }
}

pub(super) fn source<'a, 's>(
    mut paint: Paint,
    mut spot: &'s Spot<'a>,
    bounds: Option<Bounds>,
) -> Option<Source<'a, 's>> {
    let mut owner = None;
    while let Some(context) = spot.context.as_deref() {
        paint = match paint.ink {
            Ink::ContextFill => context.user.look.fill,
            Ink::ContextStroke => context.user.look.stroke?,
            _ => break,
        };
        spot = &context.user;
        owner = Some(context);
    }
    Some(Source { paint, spot, context: owner, bounds: if owner.is_some() { None } else { bounds } })
}

pub(super) fn has_corners(kind: Kind) -> bool {
    matches!(kind, Kind::Path | Kind::Line | Kind::Polyline | Kind::Polygon)
}

struct Corners<'a> {
    points: &'a [[f32; 2]],
    joints: &'a [usize],
    closed: bool,
}

impl Corners<'_> {
    fn count(&self) -> usize {
        let joints = if self.joints.is_empty() { self.points.len() / 3 } else { self.joints.len() };
        1 + joints + usize::from(self.closed)
    }

    fn way(&self, index: usize, after: bool) -> [f32; 2] {
        let [x, y] = self.points[index];
        for step in 1..=64 {
            let near = if after {
                index + step
            } else if let Some(near) = index.checked_sub(step) {
                near
            } else {
                break;
            };
            let Some(&[next_x, next_y]) = self.points.get(near) else {
                break;
            };
            let way = [next_x - x, next_y - y];
            if way != [0.0; 2] {
                return if after { way } else { way.map(|value| -value) };
            }
        }
        [0.0; 2]
    }

    fn corner(&self, place: usize) -> ([f32; 2], f32) {
        let last = self.points.len() - 1;
        let edge = self.closed && (place == 0 || place + 1 == self.count());
        let index = if edge || place == 0 {
            0
        } else if self.joints.is_empty() {
            place * 3
        } else {
            self.joints[place - 1]
        };
        let closing = [0, 1].map(|axis| self.points[0][axis] - self.points[last][axis]);
        let mut before =
            if edge && closing != [0.0; 2] { closing } else { self.way(if edge { last } else { index }, false) };
        let mut after = if self.closed && index == last && closing != [0.0; 2] {
            closing
        } else {
            self.way(if self.closed && index == last { 0 } else { index }, true)
        };
        if before == [0.0; 2] {
            before = after;
        }
        if after == [0.0; 2] {
            after = before;
        }
        let angle = |[x, y]: [f32; 2]| {
            if [x, y] == [0.0; 2] { 0.0 } else { y.atan2(x) * 180.0 / PI + if y < 0.0 { 360.0 } else { 0.0 } }
        };
        let (before, after) = (angle(before), angle(after));
        let sum = if (before - after).abs() > 180.0 { before + 360.0 + after } else { before + after };
        (self.points[index], sum / 2.0)
    }
}

struct Marker {
    target: usize,
    look: Look,
    scale: f32,
    turn: f32,
    automatic: bool,
}

impl Marker {
    fn transform(&self, point: [f32; 2], angle: f32) -> Affine {
        let turn = if self.automatic { angle + self.turn } else { self.turn };
        Matrix::new(self.scale, 0.0, 0.0, self.scale, 0.0, 0.0)
            .followed_by(&Matrix::rotation(turn))
            .followed_by(&Matrix::moved(point[0], point[1]))
            .into()
    }
}

impl<'a> Painter<'a> {
    pub(super) fn marker_reach(&mut self, user: &Spot<'a>) -> Option<f64> {
        if !has_corners(self.kind_at(user)) || user.look.markers.iter().all(Option::is_none) {
            return Some(0.0);
        }
        let mut reach = 0.0_f64;
        for slot in 0..3 {
            let Some(marker) = self.marker(slot, user) else {
                continue;
            };
            let mut spot = Spot::new(marker.look.clone(), marker.transform([0.0; 2], 0.0), user.view);
            spot.depth = user.depth;
            let Some(spot) = self.enter(marker.target, &spot) else {
                continue;
            };
            if spot.look.own.overflows || spot.look.own.filter.is_some() {
                return None;
            }
            for [x, y] in spot.window.into_iter().flatten() {
                reach = reach.max((x * x + y * y).sqrt());
            }
        }
        Some(reach)
    }

    fn marker(&mut self, slot: usize, user: &Spot<'a>) -> Option<Marker> {
        let target = self.target(user.look.markers[slot], Kind::Marker)?;
        if self.path_contains(user, target) || user.depth >= DEPTH - 2 {
            return None;
        }
        let orient = self.tree.attribute(target, Name::Orient).unwrap_or_default();
        let automatic = starts_in_any_case(orient, 0, b"auto");
        let turn = if automatic {
            if slot == 0 && orient.eq_ignore_ascii_case(b"auto-start-reverse") { 180.0 } else { 0.0 }
        } else {
            let suffix = |unit| orient.get(orient.len().saturating_sub(unit)..).unwrap_or_default();
            let factor = if suffix(4).eq_ignore_ascii_case(b"grad") {
                0.9
            } else if suffix(3).eq_ignore_ascii_case(b"rad") {
                180.0 / PI
            } else if suffix(4).eq_ignore_ascii_case(b"turn") {
                360.0
            } else {
                1.0
            };
            let mut index = 0;
            number(next_number(orient, &mut index)) as f32 * factor
        };
        let is_user = self
            .tree
            .attribute(target, Name::MarkerUnits)
            .is_some_and(|units| units.eq_ignore_ascii_case(b"userSpaceOnUse"));
        let scale = if is_user { 1.0 } else { user.look.width };
        Some(Marker { target, look: self.inherited(target), scale, turn, automatic })
    }

    pub(super) fn paint_markers(&mut self, outline: &Lines, user: &Spot<'a>, bounds: Option<Bounds>) {
        let depth = self.canvas.depth();
        let Some(mode) = self.canvas.budget.aside() else {
            return;
        };
        self.draw_markers(outline, user, bounds);
        self.canvas.finish_aside(mode, depth);
    }

    fn draw_markers(&mut self, outline: &Lines, user: &Spot<'a>, bounds: Option<Bounds>) {
        let limit_aside = self.fonts.has_rendered_text();
        if limit_aside && !self.canvas.budget.has_room_aside() {
            return;
        }
        let all = || {
            outline.paths.iter().rev().map(|path| Corners {
                points: outline.points[path.points.clone()].as_chunks::<2>().0,
                joints: &outline.joints[path.joints.clone()],
                closed: path.is_closed,
            })
        };
        let count: usize = all().map(|corners| corners.count()).sum();
        let slots = [0..1.min(count), 1..count.saturating_sub(1).max(1), count.saturating_sub(1)..count];
        let context = Rc::new(Context { user: user.clone(), bounds });
        for (slot, range) in slots.into_iter().enumerate() {
            let Some(marker) = self.marker(slot, user) else {
                continue;
            };
            let mut first = 0;
            for corners in all() {
                let end = first + corners.count();
                for index in range.start.max(first)..range.end.min(end) {
                    if limit_aside && !self.canvas.budget.has_room_aside()
                        || !self.canvas.budget.allows(WORK_OF_A_MARKER)
                    {
                        return;
                    }
                    let (point, angle) = corners.corner(index - first);
                    let matrix = marker.transform(point, angle).followed_by(&user.matrix);
                    let mut spot = Spot::new(marker.look.clone(), matrix, user.view);
                    spot.inherit_for_marker(user, Rc::clone(&context));
                    self.paint(marker.target, &spot);
                }
                first = end;
            }
        }
    }
}

pub(super) fn place_marker(tree: &Tree, index: usize, spot: &mut Spot) -> bool {
    let attribute = |name| tree.attribute(index, name);
    let length = |name, standard, whole| {
        attribute(name)
            .filter(|value| starts_number(byte(value, 0)))
            .map_or(standard, |value| pixels(value, spot.look.font_size, Reach::of(whole)))
    };
    let room = [length(Name::MarkerWidth, 3.0, spot.view[0]), length(Name::MarkerHeight, 3.0, spot.view[1])];
    if !(room[0] > 0.0 && room[1] > 0.0) {
        return false;
    }
    let frame = attribute(Name::ViewBox).and_then(Frame::parse);
    let matrix = frame
        .map_or(Matrix::IDENTITY, |frame| frame.matrix(room, attribute(Name::PreserveAspectRatio).unwrap_or_default()));
    let (origin, size) = frame.map_or(([0.0; 2], room), |frame| (frame.origin, frame.size));
    let anchor = |name, axis, words: [&[u8]; 3]| {
        let known = attribute(name).and_then(|value| words.iter().position(|word| value.eq_ignore_ascii_case(word)));
        known.map_or_else(|| length(name, 0.0, size[axis]), |place| origin[axis] + size[axis] * place as f32 / 2.0)
    };
    let (x, y) = matrix.point(
        anchor(Name::RefX, 0, [b"left", b"center", b"right"]),
        anchor(Name::RefY, 1, [b"top", b"center", b"bottom"]),
    );
    spot.matrix = Affine::from(Matrix::moved(-x, -y)).followed_by(&spot.matrix);
    if !spot.look.own.overflows {
        spot.set_window(room);
    }
    spot.matrix = Affine::from(matrix).followed_by(&spot.matrix);
    spot.view = size;
    true
}
