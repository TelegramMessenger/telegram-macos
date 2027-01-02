use crate::bubble::{AIDuckBubblePhysics, Avatar};
use crate::geometry::{larger, smaller};
use crate::{Point, Rect, Vector};
use std::f64::consts::PI;
use std::fmt::Write;

pub const OVERFLOW_ID: i64 = i64::MIN + 7;
const AVATAR_SIDE: f64 = 26.0;
const GATHER: f64 = 0.2;
const DROPLETS: usize = 9;
const OUTLINE: usize = 48;

#[derive(Clone, Copy, Debug)]
struct Pose {
    center: Point,
    side: f64,
    angle: f64,
    opacity: f64,
}

impl Pose {
    fn frame(&self) -> Rect {
        Rect::new(self.center.x - self.side / 2.0, self.center.y - self.side / 2.0, self.side, self.side)
    }
}

#[derive(Clone, Debug)]
struct Flight {
    id: i64,
    from: Rect,
    last: Rect,
    start: f64,
    duration: f64,
    holds: bool,
    reports: bool,
    steady: usize,
    landed: Option<f64>,
}

#[derive(Clone, Debug)]
struct Morph {
    opening: bool,
    last_capsule: Rect,
    carried: Option<Rect>,
    center: Option<Point>,
    start: f64,
    duration: f64,
    popped: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Landing {
    pub finished: bool,
    pub gone: bool,
}

#[derive(Clone, Debug)]
pub struct Membrane {
    pub path: String,
    pub frame: Rect,
    pub middle: Point,
    pub reach: Vector,
    pub opacity: f64,
    pub thinning: f64,
    pub turn: f64,
}

#[derive(Clone, Copy, Debug)]
pub struct Portrait {
    pub id: i64,
    pub center: Point,
    pub scale: f64,
    pub turn: f64,
    pub opacity: f64,
}

#[derive(Clone, Debug)]
pub struct SoapBubble {
    pub physics: AIDuckBubblePhysics,
    pub membrane: Option<Membrane>,
    pub droplets: Vec<[Point; 2]>,
    pub gathered: f64,
    poses: Vec<(i64, Pose)>,
    flights: Vec<Flight>,
    morph: Option<Morph>,
}

impl SoapBubble {
    pub fn new(physics: AIDuckBubblePhysics) -> Self {
        let mut bubble = Self {
            physics,
            membrane: None,
            droplets: Vec::new(),
            gathered: 1.0,
            poses: Vec::new(),
            flights: Vec::new(),
            morph: None,
        };
        bubble.render();
        bubble
    }

    pub fn advance(&mut self, elapsed: f64) {
        self.physics.advance(elapsed);
        self.render();
    }

    pub fn set_members(&mut self, ids: &[i64]) {
        self.physics.set_members(ids);
        self.render();
    }

    pub fn is_calm(&self) -> bool {
        self.morph.is_none() && self.flights.is_empty() && self.droplets.is_empty() && self.physics.is_calm()
    }

    pub fn popped(&self) -> bool {
        self.morph.as_ref().is_some_and(|morph| morph.popped)
    }

    pub fn core(&self) -> Option<(Point, f64)> {
        let level = self.physics.core_level;
        (level > 0.02).then(|| (self.flip(self.physics.projected()), smaller(1.0, level * 1.2)))
    }

    pub fn portraits(&self) -> impl ExactSizeIterator<Item = Portrait> {
        self.poses.iter().map(|(id, pose)| Portrait {
            id: *id,
            center: self.flip(pose.center),
            scale: pose.side / AVATAR_SIDE,
            turn: -pose.angle * 180.0 / PI,
            opacity: pose.opacity,
        })
    }

    pub fn avatar_frames(&self) -> impl ExactSizeIterator<Item = Rect> {
        let side = self.physics.layout.avatar * 2.0 * self.physics.scale();
        self.physics.avatars.iter().map(move |avatar| {
            let resting = Pose { center: self.physics.avatar_screen_position(avatar), side, angle: 0.0, opacity: 1.0 };
            self.flip_rect(self.flying(avatar.id).unwrap_or(resting).frame())
        })
    }

    pub fn fly(
        &mut self,
        id: i64,
        from: Rect,
        landing: Rect,
        start: f64,
        duration: f64,
        holds: bool,
        reports: bool,
    ) -> bool {
        if self.pose(id).is_none() {
            return false;
        }
        let (from, last) = (self.flip_rect(from), self.flip_rect(landing));
        let flight = Flight { id, from, last, start, duration, holds, reports, steady: 0, landed: None };
        match self.flights.iter_mut().find(|flight| flight.id == id) {
            Some(place) => *place = flight,
            None => self.flights.push(flight),
        }
        true
    }

    pub fn clear_flights(&mut self) {
        self.flights.clear();
        self.morph = None;
        self.droplets.clear();
    }

    pub fn advance_flights(&mut self, now: f64, landings: &[(i64, Option<Rect>)]) -> Vec<Landing> {
        let mut answers = vec![Landing::default(); landings.len()];
        for mut flight in std::mem::take(&mut self.flights) {
            let place = landings.iter().position(|(id, _)| *id == flight.id);
            let landing = place.and_then(|place| landings[place].1).map(|rect| self.flip_rect(rect));
            let rest = if flight.holds { None } else { self.resting(flight.id) };
            let target = rest.map(|rest| rest.frame()).or(landing).unwrap_or(flight.last);
            let moved = (target.mid_x() - flight.last.mid_x()).abs()
                + (target.mid_y() - flight.last.mid_y()).abs()
                + (target.width - flight.last.width).abs();
            flight.steady = if moved < 0.25 { flight.steady + 1 } else { 0 };
            flight.last = target;
            let t = progress(now, flight.start, flight.duration);
            let e = eased(t);
            let a = Point::new(flight.from.mid_x(), flight.from.mid_y());
            let b = Point::new(target.mid_x(), target.mid_y());
            let (low, high) = if a.y <= b.y { (a, b) } else { (b, a) };
            let control =
                Point::new((a.x + b.x) / 2.0 - (high.y - low.y) * 0.22, (a.y + b.y) / 2.0 + (high.x - low.x) * 0.22);
            let u = 1.0 - e;
            let center = Point::new(
                u * u * a.x + 2.0 * u * e * control.x + e * e * b.x,
                u * u * a.y + 2.0 * u * e * control.y + e * e * b.y,
            );
            let side = flight.from.width + (target.width - flight.from.width) * e;
            for (_, pose) in self.poses.iter_mut().filter(|(id, _)| *id == flight.id) {
                *pose = Pose { center, side, angle: rest.map_or(0.0, |rest| rest.angle) * e, opacity: 1.0 };
            }
            let mut answer = Landing::default();
            if t >= 1.0 {
                let landed = *flight.landed.get_or_insert(now);
                answer.finished = flight.reports && (flight.steady >= 2 || now - landed > 0.35);
                flight.reports &= !answer.finished;
                answer.gone = !flight.holds && !flight.reports;
            }
            if let Some(place) = place {
                answers[place] = answer;
            }
            if !answer.gone {
                self.flights.push(flight);
            }
        }
        answers
    }

    pub fn morph(&mut self, opening: bool, capsule: Rect, now: f64, duration: f64) {
        self.morph = Some(Morph {
            opening,
            last_capsule: self.flip_rect(capsule),
            carried: None,
            center: None,
            start: now,
            duration,
            popped: false,
        });
    }

    pub fn advance_morph(&mut self, now: f64, capsule: Option<Rect>) {
        let Some(mut state) = self.morph.take() else {
            return;
        };
        let header = capsule.map_or(state.last_capsule, |rect| self.flip_rect(rect));
        state.last_capsule = header;
        let t = progress(now, state.start, state.duration);
        let e = eased(t);
        let carried = self.flying_box().or(state.carried).unwrap_or(header);
        state.carried = Some(carried);
        let capsule = carried.inset(-4.0);
        let radius = self.physics.radius();
        let bubble = self.physics.projected();
        let mut need = 0.0;
        for pose in self.flights.iter().filter_map(|flight| self.pose(flight.id)) {
            let (dx, dy) = (pose.center.x - bubble.x, pose.center.y - bubble.y);
            let reach = dx.hypot(dy) + pose.side / 2.0;
            let wall = radius * self.physics.shape(dy.atan2(dx)) * 0.985 + 0.5;
            need = larger(need, reach / larger(1.0, wall));
        }
        let contain = clamped((need - 1.0) * 3.0) * if state.opening { 1.0 } else { 1.0 - smooth(0.85, 1.0, t) };
        let to_capsule = larger(contain, if state.opening { smooth(0.0, 0.3, e) } else { 1.0 - smooth(0.6, 1.0, e) });
        let center = Point::new(
            bubble.x + (capsule.mid_x() - bubble.x) * to_capsule,
            bubble.y + (capsule.mid_y() - bubble.y) * to_capsule,
        );
        let previous = state.center.replace(center).unwrap_or(center);
        let elapsed = now - state.start;
        self.gathered = if state.opening { 1.0 } else { smooth(0.0, 1.0, elapsed / (GATHER * 1.4)) };
        if state.popped {
            self.membrane = None;
        } else {
            self.droplets = if state.opening || self.gathered >= 1.0 {
                Vec::new()
            } else {
                self.droplet_paths(capsule, 1.0 - self.gathered)
            };
            let points = self.outline(capsule, center, previous, to_capsule, e);
            let thinning = if state.opening { smooth(0.7, 1.0, e) } else { 1.0 - smooth(0.55, 1.0, self.gathered) };
            let forming = if state.opening { 1.0 } else { smooth(0.45, 0.95, self.gathered) };
            self.membrane = Some(self.shape(&points, center, None, forming, thinning));
        }
        if t >= 1.0 && !state.opening {
            self.render();
        } else {
            self.morph = Some(state);
        }
    }

    pub fn pop(&mut self) -> bool {
        let Some(state) = self.morph.as_mut().filter(|state| !state.popped) else {
            return false;
        };
        state.popped = true;
        let capsule = state.last_capsule;
        self.membrane = None;
        self.droplets = self.droplet_paths(self.flying_box().unwrap_or(capsule).inset(-4.0), 1.0);
        true
    }

    fn render(&mut self) {
        if self.morph.is_none() {
            let side = self.physics.radius() * 2.0;
            let center = self.physics.projected();
            self.membrane = Some(self.shape(&self.physics.nodes, center, Some(side), 1.0, 0.0));
        }
        let avatars = &self.physics.avatars;
        if self.flights.is_empty() {
            let mut poses = std::mem::take(&mut self.poses);
            poses.clear();
            poses.extend(avatars.iter().map(|avatar| (avatar.id, self.resting_pose(avatar))));
            self.poses = poses;
            return;
        }
        let mut poses: Vec<_> = self
            .flights
            .iter()
            .filter(|flight| avatars.iter().all(|avatar| avatar.id != flight.id))
            .filter_map(|flight| Some((flight.id, self.pose(flight.id)?)))
            .collect();
        poses.sort_by_key(|(id, _)| *id);
        poses.extend(
            avatars
                .iter()
                .filter_map(|avatar| Some((avatar.id, self.flying(avatar.id).or_else(|| self.resting(avatar.id))?))),
        );
        self.poses = poses;
    }

    fn pose(&self, id: i64) -> Option<Pose> {
        self.poses.iter().find(|(own, _)| *own == id).map(|(_, pose)| *pose)
    }

    fn flying(&self, id: i64) -> Option<Pose> {
        self.pose(id).filter(|_| self.flights.iter().any(|flight| flight.id == id))
    }

    fn resting(&self, id: i64) -> Option<Pose> {
        self.physics.avatars.iter().find(|avatar| avatar.id == id).map(|avatar| self.resting_pose(avatar))
    }

    fn resting_pose(&self, avatar: &Avatar) -> Pose {
        let bob = 1.0 + 0.025 * (self.physics.time * 0.9 + avatar.phase).sin();
        let presence = larger(0.0, avatar.presence);
        let kind = if avatar.id == OVERFLOW_ID { 0.8 } else { 1.0 };
        Pose {
            center: self.physics.avatar_screen_position(avatar),
            side: self.physics.layout.avatar * 2.0 * self.physics.scale() * presence * bob * kind,
            angle: avatar.angle,
            opacity: smaller(1.0, presence * 1.4),
        }
    }

    fn flip(&self, point: Point) -> Point {
        Point::new(point.x, self.physics.bounds.max_y() - point.y)
    }

    fn flip_rect(&self, rect: Rect) -> Rect {
        Rect::new(rect.x, self.physics.bounds.max_y() - rect.max_y(), rect.width, rect.height)
    }

    fn flying_box(&self) -> Option<Rect> {
        let frames = self.flights.iter().filter_map(|flight| Some(self.pose(flight.id)?.frame()));
        frames.reduce(|all, frame| all.around(frame))
    }

    fn droplet_paths(&self, capsule: Rect, spread: f64) -> Vec<[Point; 2]> {
        let droplet = |index: usize| {
            let start = capsule_point(capsule, index as f64 / DROPLETS as f64 * 2.0 * PI + 0.3);
            let (dx, dy) = (start.x - capsule.mid_x(), start.y - capsule.mid_y());
            let length = larger(0.001, dx.hypot(dy));
            let distance = (5.0 + (index % 3) as f64 * 3.0) * spread;
            let end = Point::new(start.x + dx / length * distance, start.y + dy / length * distance - 3.0 * spread);
            [self.flip(start), self.flip(end)]
        };
        (0..DROPLETS).map(droplet).collect()
    }

    fn outline(&self, capsule: Rect, center: Point, previous: Point, to_capsule: f64, e: f64) -> Vec<Point> {
        let radius = self.physics.radius();
        let bubble = self.physics.projected();
        let velocity = Vector::new(center.x - previous.x, center.y - previous.y);
        let speed = velocity.length_hypot();
        let heading =
            if speed > 0.01 { Vector::new(velocity.dx / speed, velocity.dy / speed) } else { Vector::new(1.0, 0.0) };
        let stretch = 0.16 * (PI * e).sin() * smaller(1.0, speed / 4.0);
        let point = |index: usize| {
            let angle = index as f64 / OUTLINE as f64 * 2.0 * PI;
            let r = radius * self.physics.shape(angle);
            let round = Point::new(bubble.x + r * angle.cos() - center.x, bubble.y + r * angle.sin() - center.y);
            let edge = capsule_point(capsule, angle);
            let pill = Point::new(edge.x - center.x, edge.y - center.y);
            let offset =
                Point::new(round.x + (pill.x - round.x) * to_capsule, round.y + (pill.y - round.y) * to_capsule);
            let along = offset.x * heading.dx + offset.y * heading.dy;
            let across = Point::new(offset.x - along * heading.dx, offset.y - along * heading.dy);
            let x = along * (1.0 + stretch) * heading.dx + across.x * (1.0 - stretch * 0.5);
            let y = along * (1.0 + stretch) * heading.dy + across.y * (1.0 - stretch * 0.5);
            Point::new(center.x + x, center.y + y)
        };
        (0..OUTLINE).map(point).collect()
    }

    fn shape(&self, points: &[Point], center: Point, side: Option<f64>, forming: f64, thinning: f64) -> Membrane {
        let count = points.len();
        let curve_at = |index: usize| {
            let (before, from) = (points[(index + count - 1) % count], points[index]);
            let (to, after) = (points[(index + 1) % count], points[(index + 2) % count]);
            let first = Point::new(from.x + (to.x - before.x) / 6.0, from.y + (to.y - before.y) / 6.0);
            let second = Point::new(to.x - (after.x - from.x) / 6.0, to.y - (after.y - from.y) / 6.0);
            [first, second, to]
        };
        let mut whole = Rect::new(points[0].x, points[0].y, 0.0, 0.0);
        for point in points {
            whole = whole.around(Rect::new(point.x, point.y, 0.0, 0.0));
        }
        for index in 0..count {
            let from = points[index];
            let [first, second, to] = curve_at(index);
            let mid_x = (from.x + 3.0 * (first.x + second.x) + to.x) / 8.0;
            let mid_y = (from.y + 3.0 * (first.y + second.y) + to.y) / 8.0;
            whole = whole.around(Rect::new(mid_x, mid_y, 0.0, 0.0));
        }
        let frame = whole.inset(-8.0);
        let bottom = frame.max_y();
        let mut bytes = Vec::with_capacity(count * 40);
        bytes.push(b'M');
        push_rounded(&mut bytes, (points[0].x - frame.x) * 100.0);
        bytes.push(b' ');
        push_rounded(&mut bytes, (bottom - points[0].y) * 100.0);
        for index in 0..count {
            let [a, b, p] = curve_at(index);
            bytes.push(b'C');
            push_rounded(&mut bytes, (a.x - frame.x) * 100.0);
            bytes.push(b' ');
            push_rounded(&mut bytes, (bottom - a.y) * 100.0);
            bytes.push(b' ');
            push_rounded(&mut bytes, (b.x - frame.x) * 100.0);
            bytes.push(b' ');
            push_rounded(&mut bytes, (bottom - b.y) * 100.0);
            bytes.push(b' ');
            push_rounded(&mut bytes, (p.x - frame.x) * 100.0);
            bytes.push(b' ');
            push_rounded(&mut bytes, (bottom - p.y) * 100.0);
        }
        bytes.push(b'Z');
        let path = String::from_utf8(bytes).unwrap_or_default();
        let (width, height) = side.map_or((whole.width, whole.height), |side| (side, side));
        Membrane {
            path,
            frame: self.flip_rect(frame),
            middle: self.flip(center),
            reach: Vector::new(width / 2.0, height / 2.0),
            opacity: self.physics.opacity() * forming,
            thinning,
            turn: self.physics.time * 0.35,
        }
    }
}

#[inline]
fn push_rounded(out: &mut Vec<u8>, value: f64) {
    let scaled = value.round();
    if !scaled.is_finite() || scaled.abs() > 1e9 {
        let rounded = scaled / 100.0;
        let mut text = String::new();
        let _ = write!(text, "{rounded:?}");
        out.extend_from_slice(text.as_bytes());
        return;
    }
    let mut buf = [0u8; 32];
    let mut len = 0;
    if scaled.is_sign_negative() {
        buf[len] = b'-';
        len += 1;
    }
    let mag = scaled.abs() as u64;
    let whole = mag / 100;
    let frac = mag % 100;
    if whole == 0 {
        buf[len] = b'0';
        len += 1;
    } else {
        let mut w = whole;
        let start = len;
        while w > 0 {
            buf[len] = b'0' + (w % 10) as u8;
            len += 1;
            w /= 10;
        }
        buf[start..len].reverse();
    }
    buf[len] = b'.';
    len += 1;
    buf[len] = b'0' + (frac / 10) as u8;
    len += 1;
    let d2 = frac % 10;
    if d2 != 0 {
        buf[len] = b'0' + d2 as u8;
        len += 1;
    }
    out.extend_from_slice(&buf[..len]);
}

fn clamped(x: f64) -> f64 {
    larger(0.0, smaller(1.0, x))
}

fn smooth(a: f64, b: f64, x: f64) -> f64 {
    let t = clamped((x - a) / (b - a));
    t * t * (3.0 - 2.0 * t)
}

fn progress(now: f64, start: f64, duration: f64) -> f64 {
    clamped((now - start) / larger(0.001, duration))
}

fn eased(t: f64) -> f64 {
    1.0 - (1.0 - t).powf(2.6)
}

fn capsule_point(rect: Rect, angle: f64) -> Point {
    let b = smaller(rect.width, rect.height) / 2.0;
    let half = larger(0.0, larger(rect.width, rect.height) / 2.0 - b);
    let (dx, dy) = (angle.cos(), angle.sin());
    let (flat, steep) = if rect.width >= rect.height { (dx, dy) } else { (dy, dx) };
    let inside = |t: f64| {
        let (along, across) = (t * flat, t * steep);
        let off = along - larger(-half, smaller(half, along));
        off * off + across * across <= b * b
    };
    let (mut low, mut high) = (0.0, half + b + 1.0);
    for _ in 0..18 {
        let mid = (low + high) / 2.0;
        if inside(mid) { low = mid } else { high = mid }
    }
    Point::new(rect.mid_x() + low * dx, rect.mid_y() + low * dy)
}
