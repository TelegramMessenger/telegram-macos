use std::f64::consts::{PI, TAU};
use std::hint::black_box;

pub const PAST: usize = 8;
pub const SYMBOL_LAG: [f64; 2] = [0.03, 0.16];
pub const MODEL_LAG: [f64; 2] = [0.06, 0.2];
pub const MODEL_SIDE: f64 = 94.0;
pub const SYMBOL_SIDE: f64 = 21.0;

const CELLS_LIMIT: f64 = 65_536.0;
const INTEGER_LIMIT: f64 = 9_223_372_036_854_775_808.0;
const BAND: f64 = 90.0;
pub(crate) const MARGIN: f64 = BAND * 1.3;
const FRONT_SPEED: f64 = 620.0;
const DRIFT_VELOCITY: [f64; 2] = [-2.5, -4.0];
const COVER: f64 = 0.66;
const LARGEST_COVER: f64 = MODEL_SIDE * COVER;
#[allow(clippy::approx_constant)]
const ROUNDED_TURN: f64 = 6.283;
const SCATTER: [f64; 2] = [38.0, 32.0];
const SWEEP_BOUND: f64 = 1e9;
const ORBIT_EPS: f64 = 0.01;

const SYMBOLS: Lattice = Lattice { step: [44.0, 38.0], velocity: DRIFT_VELOCITY, orbit: [2.0, 7.0], margin: MARGIN };
const MODELS: Lattice =
    Lattice { step: [170.0, 150.0], velocity: DRIFT_VELOCITY, orbit: [5.0, 12.0], margin: MARGIN + 60.0 };

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Moment {
    pub path: [f64; 2],
    pub flow: [f64; 2],
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Motion {
    pub now: Moment,
    pub past: [Moment; PAST],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    pub size: [f64; 2],
    pub reveal_center: [f64; 2],
    pub time: f64,
    pub born_at: f64,
    pub shown_at: Option<f64>,
    pub offset: [f64; 2],
    pub tilt: [f64; 2],
    pub symbols: Motion,
    pub models: Motion,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Symbol {
    pub key: i64,
    pub point: [f64; 2],
    pub scale: f64,
    pub degrees: f64,
    pub opacity: f32,
    pub shine: Option<f32>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Model {
    pub key: i64,
    pub point: [f64; 2],
    pub scale: f64,
    pub degrees: f64,
    pub opacity: f32,
    pub group: u8,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Placement {
    pub symbols: Vec<Symbol>,
    pub models: Vec<Model>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StillItem {
    pub point: [f64; 2],
    pub side: f64,
    pub degrees: f64,
    pub hash: f64,
    pub opacity: f64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct StillPlacement {
    pub models: Vec<StillItem>,
    pub symbols: Vec<StillItem>,
}

pub(crate) struct Lattice {
    pub step: [f64; 2],
    pub velocity: [f64; 2],
    pub orbit: [f64; 2],
    pub margin: f64,
}

pub(crate) struct Cells {
    lattice: &'static Lattice,
    width: f64,
    time: f64,
    origin: f64,
    rows: [i64; 2],
    past: [[f64; 2]; PAST],
}

pub(crate) struct Row {
    pub index: i64,
    shift: f64,
    pub columns: [i64; 2],
}

struct Spot {
    key: i64,
    point: [f64; 2],
    side: f64,
    degrees: f64,
    hash: f64,
}

#[derive(Clone, Copy)]
struct Circle {
    center: [f64; 2],
    radius: f64,
    edge: f64,
    tol: f64,
}

struct Pose {
    side: f64,
    degrees: f64,
    twinkle: f64,
    opacity: f64,
}

impl Motion {
    pub(crate) fn is_finite(&self) -> bool {
        let mut all = std::iter::once(&self.now).chain(&self.past);
        all.all(|moment| moment.path.iter().chain(&moment.flow).all(|value| value.is_finite()))
    }
}

pub fn past_times(time: f64, lag: [f64; 2]) -> [f64; PAST] {
    std::array::from_fn(|index| time - (lag[0] + (lag[1] - lag[0]) * index as f64 / 7.0))
}

pub fn place(frame: &Frame) -> Option<Placement> {
    let size = frame.size;
    if !is_usable(frame) {
        return None;
    }
    let since = frame.time - frame.born_at;
    let shader_time = frame.time % 3600.0;
    let shader_since = if since > 100.0 { 100.0 } else { since };
    let strength = smooth(clamp(frame.tilt[0].hypot(frame.tilt[1]) / 0.14));
    let band_at = 0.5 + frame.tilt[0] * 1.6 + frame.tilt[1] * 1.2;
    let spots = spots(&MODELS.cells(size, frame.time, frame.offset, &frame.models)?);
    let cells = SYMBOLS.cells(size, frame.time, frame.offset, &frame.symbols)?;
    let max_distance = if size[0] >= 2.0 * BAND && size[1] >= 2.0 * BAND {
        let dx = frame.reveal_center[0].abs().max((size[0] - frame.reveal_center[0]).abs());
        let dy = frame.reveal_center[1].abs().max((size[1] - frame.reveal_center[1]).abs());
        let distance = dx.hypot(dy);
        if distance.is_finite() { Some(distance * (1.0 + 1e-12) + 1e-9) } else { None }
    } else {
        None
    };
    let time_safe = (frame.time * TAU).is_finite();
    let all_entered = time_safe && max_distance.is_some_and(|d| (since - d / FRONT_SPEED) / 0.45 >= 1.0);
    let no_flash = max_distance.is_some_and(|d| (shader_since - d / FRONT_SPEED - 0.18) / 0.14 > 28.0);
    let steady = all_entered && no_flash;
    let mut placement = Placement::default();
    if since >= 0.0 {
        let rows = (cells.rows[1] - cells.rows[0] + 1).max(0) as usize;
        let cols = ((size[0] + cells.lattice.margin * 2.0) / cells.lattice.step[0] + 2.0).max(0.0) as usize;
        placement.symbols.reserve(rows.saturating_mul(cols).min(CELLS_LIMIT as usize));
    }
    each_symbol(&cells, &spots, |key, hash, raw| {
        let (point, squeeze) = squeezed(raw, size);
        let alpha = if squeeze == 1.0 { 1.0 } else { visibility(squeeze) };
        if alpha <= 0.0 {
            return;
        }
        let (enter, mut shine) = if steady {
            (1.0, 0.0)
        } else {
            let distance = (point[0] - frame.reveal_center[0]).hypot(point[1] - frame.reveal_center[1]);
            let enter = if all_entered { 1.0 } else { entrance(distance, since) };
            let shine = if no_flash { 0.0 } else { flash(distance, shader_since) };
            (enter, shine)
        };
        if enter > 0.01 {
            let pose = Pose::new(hash, shader_time);
            if strength != 0.0 {
                let across = point[0] / size[0] * 0.55 + point[1] / size[1] * 0.45;
                let away = (across - band_at) / 0.11;
                shine += strength * (-(away * away)).exp();
            }
            let shine = if shine < 1.0 { shine } else { 1.0 };
            let light = shine * alpha * 0.85;
            placement.symbols.push(Symbol {
                key,
                point,
                scale: pose.side * squeeze * enter * (1.0 + 0.35 * shine + 0.1 * pose.twinkle) / SYMBOL_SIDE,
                degrees: pose.degrees,
                opacity: (alpha * pose.opacity * 0.42) as f32,
                shine: (light > 0.01).then_some(light as f32),
            });
        }
    });
    if let Some(shown_at) = frame.shown_at {
        let appear = clamp((frame.time - shown_at) / 0.4);
        placement.models.reserve(spots.len());
        placement.models.extend(spots.iter().filter_map(|spot| spot.model(frame, since, appear, all_entered)));
    }
    Some(placement)
}

pub fn still(size: [f64; 2]) -> Option<StillPlacement> {
    if !size.iter().all(|side| side.is_finite()) {
        return None;
    }
    let motion = Motion::default();
    let spots = spots(&MODELS.cells(size, 0.0, [0.0; 2], &motion)?);
    let cells = SYMBOLS.cells(size, 0.0, [0.0; 2], &motion)?;
    let models = spots.iter().map(|spot| StillItem {
        point: spot.floating(0.0),
        side: spot.side,
        degrees: spot.degrees,
        hash: spot.hash,
        opacity: 1.0,
    });
    let mut placement = StillPlacement { models: models.collect(), symbols: Vec::new() };
    each_symbol(&cells, &spots, |_, hash, point| {
        let pose = Pose::new(hash, 0.0);
        let side = pose.side * (1.0 + 0.1 * pose.twinkle);
        placement.symbols.push(StillItem { point, side, degrees: pose.degrees, hash, opacity: pose.opacity });
    });
    Some(placement)
}

fn is_usable(frame: &Frame) -> bool {
    let pairs = [frame.size, frame.reveal_center, frame.offset, frame.tilt, [frame.time, frame.born_at]];
    pairs.as_flattened().iter().all(|value| value.is_finite())
        && frame.shown_at.is_none_or(f64::is_finite)
        && frame.size[0] > 0.0
        && frame.size[1] > 0.0
        && frame.symbols.is_finite()
        && frame.models.is_finite()
}

fn each_symbol(cells: &Cells, spots: &[Spot], mut found: impl FnMut(i64, f64, [f64; 2])) {
    let highest = cells.past.iter().map(|past| past[1]).fold(f64::INFINITY, f64::min);
    let lowest = cells.past.iter().map(|past| past[1]).fold(f64::NEG_INFINITY, f64::max);
    let left_past = cells.past.iter().map(|past| past[0]).fold(f64::INFINITY, f64::min);
    let right_past = cells.past.iter().map(|past| past[0]).fold(f64::NEG_INFINITY, f64::max);
    let reach_y = LARGEST_COVER + cells.lattice.orbit[1] + SCATTER[1] / 2.0 + 1.0;
    let reach_x = LARGEST_COVER + cells.lattice.orbit[1] + SCATTER[0] / 2.0 + 1.0;
    let mut all: Vec<Circle> = spots.iter().map(Spot::circle).collect();
    all.sort_unstable_by(|a, b| a.center[1].total_cmp(&b.center[1]));
    let mut y_lo = 0usize;
    let mut y_hi = 0usize;
    let mut row_circles: Vec<Circle> = Vec::new();
    let [step_x, step_y] = cells.lattice.step;
    let [least, most] = cells.lattice.orbit;
    let orbit_span = most - least;
    let max_reach_x = LARGEST_COVER + most + 2.0 * ORBIT_EPS;
    let past_safe = (cells.time * TAU).is_finite()
        && left_past.abs() < SWEEP_BOUND
        && right_past.abs() < SWEEP_BOUND
        && highest.abs() < SWEEP_BOUND
        && lowest.abs() < SWEEP_BOUND
        && all.iter().all(|c| c.center[0].abs() < SWEEP_BOUND && c.center[1].abs() < SWEEP_BOUND);
    for row in cells.rows() {
        let base = row.index as f64 * step_y;
        let reach = reach_y + (base.abs() + highest.abs() + lowest.abs()) * 1e-12;
        let y_min = base + highest - reach;
        let y_max = base + lowest + reach;
        while y_lo < all.len() && all[y_lo].center[1] < y_min {
            y_lo += 1;
        }
        if y_hi < y_lo {
            y_hi = y_lo;
        }
        while y_hi < all.len() && all[y_hi].center[1] <= y_max {
            y_hi += 1;
        }
        row_circles.clear();
        row_circles.extend_from_slice(&all[y_lo..y_hi]);
        let row_safe = past_safe && base.abs() < SWEEP_BOUND;
        if row_safe && row_circles.len() > 1 {
            row_circles.sort_unstable_by(|a, b| a.center[0].total_cmp(&b.center[0]));
        }
        let mut x_lo = 0usize;
        for column in row.columns[0]..=row.columns[1] {
            let hash = hash(row.index, column);
            if fraction(hash * 23.17) <= 0.24 {
                continue;
            }
            let col_x = column as f64 * step_x + row.shift;
            if row_safe && !row_circles.is_empty() && col_x.abs() < SWEEP_BOUND {
                let sweep_min = col_x + left_past - reach_x;
                while x_lo < row_circles.len() && row_circles[x_lo].center[0] < sweep_min {
                    x_lo += 1;
                }
                let past = cells.past[((fraction(hash * 29.3) * 8.0) as usize).min(PAST - 1)];
                let radius = least + orbit_span * fraction(hash * 31.7);
                let sx = (fraction(hash * 3.1) - 0.5) * SCATTER[0];
                let sy = (fraction(hash * 6.7) - 0.5) * SCATTER[1];
                let base_x = col_x + past[0];
                let base_y = base + past[1];
                let ox = base_x + sx;
                let oy = base_y + sy;
                let mut covered = false;
                let mut first_cand = usize::MAX;
                let mut last_cand = 0usize;
                let limit_x = ox + max_reach_x;
                let mut idx = x_lo;
                while idx < row_circles.len() {
                    let c = &row_circles[idx];
                    if c.center[0] > limit_x {
                        break;
                    }
                    let dx = c.center[0] - ox;
                    let dy = c.center[1] - oy;
                    let max_r = c.radius + radius + ORBIT_EPS;
                    if dx.abs() < max_r && dy.abs() < max_r {
                        let d2 = dx * dx + dy * dy;
                        let inner = c.radius - radius - ORBIT_EPS;
                        if inner > 0.0 && d2 < inner * inner {
                            covered = true;
                            break;
                        }
                        if d2 < max_r * max_r {
                            if first_cand == usize::MAX {
                                first_cand = idx;
                            }
                            last_cand = idx + 1;
                        }
                    }
                    idx += 1;
                }
                if covered {
                    continue;
                }
                let period = 9.0 + 11.0 * fraction(hash * 37.1);
                let turn = if fraction(hash * 43.3) < 0.5 { -TAU } else { TAU };
                let (sin, cos) = (turn * cells.time / period + hash * ROUNDED_TURN).sin_cos();
                let raw = [base_x + radius * cos + sx, base_y + radius * sin + sy];
                if first_cand == usize::MAX || !row_circles[first_cand..last_cand].iter().any(|c| c.contains(raw)) {
                    found(key(row.index, column), hash, raw);
                }
            } else {
                let point = cells.point(&row, column, hash);
                let raw = [
                    point[0] + (fraction(hash * 3.1) - 0.5) * SCATTER[0],
                    point[1] + (fraction(hash * 6.7) - 0.5) * SCATTER[1],
                ];
                if !row_circles.iter().any(|circle| circle.contains(raw)) {
                    found(key(row.index, column), hash, raw);
                }
            }
        }
    }
}

fn spots(cells: &Cells) -> Vec<Spot> {
    let rows = (cells.rows[1] - cells.rows[0] + 1).max(0) as usize;
    let cols = ((cells.width + cells.lattice.margin * 2.0) / cells.lattice.step[0] + 3.0).max(0.0) as usize;
    let mut spots = Vec::with_capacity(rows.saturating_mul(cols).min(CELLS_LIMIT as usize));
    for row in cells.rows() {
        for column in row.columns[0]..=row.columns[1] {
            let hash = hash(row.index, column);
            let point = cells.point(&row, column, hash);
            spots.push(Spot {
                key: key(row.index, column),
                point: [point[0] + (fraction(hash * 3.7) - 0.5) * 76.0, point[1] + (fraction(hash * 5.3) - 0.5) * 64.0],
                side: 62.0 + 32.0 * fraction(hash * 11.9),
                degrees: (fraction(hash * 17.3) - 0.5) * 22.0,
                hash,
            });
        }
    }
    spots
}

impl Lattice {
    pub fn cells(&'static self, size: [f64; 2], time: f64, offset: [f64; 2], motion: &Motion) -> Option<Cells> {
        let [x, y] = black_box(self.velocity);
        let (speed, (sin, cos)) = (x.hypot(y), y.atan2(x).sin_cos());
        let shift = |moment: &Moment| {
            let [x, y] = moment.path;
            [
                speed * (x * cos - y * sin) + moment.flow[0] + offset[0],
                speed * (x * sin + y * cos) + moment.flow[1] + offset[1],
            ]
        };
        let [left, top] = shift(&motion.now);
        let rows = span(-self.margin - top, size[1] + self.margin - top, self.step[1])?;
        span(-self.margin - left - self.step[0], size[0] + self.margin - left + self.step[0], self.step[0])?;
        let columns = (size[0] + self.margin * 2.0) / self.step[0] + 3.0;
        if (rows[1] - rows[0] + 1) as f64 * columns > CELLS_LIMIT {
            return None;
        }
        let past = std::array::from_fn(|index| shift(&motion.past[index]));
        Some(Cells { lattice: self, width: size[0], time, origin: left, rows, past })
    }
}

impl Cells {
    pub fn rows(&self) -> impl Iterator<Item = Row> {
        let (step, margin) = (self.lattice.step[0], self.lattice.margin);
        (self.rows[0]..=self.rows[1]).filter_map(move |index| {
            let shift = if index % 2 == 0 { 0.0 } else { step / 2.0 };
            let columns = span(-margin - self.origin - shift, self.width + margin - self.origin - shift, step)?;
            Some(Row { index, shift, columns })
        })
    }

    pub fn point(&self, row: &Row, column: i64, hash: f64) -> [f64; 2] {
        let past = self.past[((fraction(hash * 29.3) * 8.0) as usize).min(PAST - 1)];
        let [least, most] = self.lattice.orbit;
        let radius = least + (most - least) * fraction(hash * 31.7);
        let period = 9.0 + 11.0 * fraction(hash * 37.1);
        let turn = if fraction(hash * 43.3) < 0.5 { -TAU } else { TAU };
        let (sin, cos) = (turn * self.time / period + hash * ROUNDED_TURN).sin_cos();
        [
            column as f64 * self.lattice.step[0] + row.shift + past[0] + radius * cos,
            row.index as f64 * self.lattice.step[1] + past[1] + radius * sin,
        ]
    }
}

impl Spot {
    fn circle(&self) -> Circle {
        let radius = self.side * COVER;
        let edge = radius * radius;
        Circle { center: self.point, radius, edge, tol: edge * 1e-12 }
    }

    fn floating(&self, time: f64) -> [f64; 2] {
        [self.point[0], self.point[1] + 3.0 * (time * 0.35 + self.hash * 2.0 * PI).sin()]
    }

    fn model(&self, frame: &Frame, since: f64, appear: f64, all_entered: bool) -> Option<Model> {
        let (point, squeeze) = squeezed(self.floating(frame.time), frame.size);
        let alpha = (if squeeze == 1.0 { 1.0 } else { visibility(squeeze) }) * appear;
        if alpha <= 0.0 {
            return None;
        }
        let enter = if all_entered {
            1.0
        } else {
            let distance = (point[0] - frame.reveal_center[0]).hypot(point[1] - frame.reveal_center[1]);
            entrance(distance, since)
        };
        (enter > 0.01).then(|| Model {
            key: self.key,
            point,
            scale: self.side * squeeze * enter / MODEL_SIDE,
            degrees: self.degrees,
            opacity: alpha as f32,
            group: group(self.hash),
        })
    }
}

impl Circle {
    #[inline]
    fn contains(&self, point: [f64; 2]) -> bool {
        let [x, y] = [self.center[0] - point[0], self.center[1] - point[1]];
        if !(x.abs() < self.radius && y.abs() < self.radius) {
            return false;
        }
        let square = x * x + y * y;
        if (square - self.edge).abs() > self.tol { square < self.edge } else { x.hypot(y) < self.radius }
    }
}

impl Pose {
    fn new(hash: f64, time: f64) -> Self {
        let (turn, size) = (fraction(hash * 7.31), fraction(hash * 41.9));
        let wave = 0.5 + 0.5 * (time * (0.35 + 0.55 * turn) + hash * ROUNDED_TURN).sin();
        let twinkle = wave * wave;
        Self {
            side: 21.0 * (0.55 + 0.75 * size * size),
            degrees: (turn - 0.5) * 70.0,
            twinkle,
            opacity: 0.55 + 0.45 * twinkle,
        }
    }
}

fn span(from: f64, to: f64, step: f64) -> Option<[i64; 2]> {
    let (first, last) = ((from / step).floor(), (to / step).ceil());
    let is_whole = first.abs() < INTEGER_LIMIT && last.abs() < INTEGER_LIMIT;
    (is_whole && first <= last && last - first < CELLS_LIMIT).then_some([first as i64, last as i64])
}

pub fn squeezed(point: [f64; 2], size: [f64; 2]) -> ([f64; 2], f64) {
    let (x, horizontal) = squeezed_axis(point[0], size[0]);
    let (y, vertical) = squeezed_axis(point[1], size[1]);
    ([x, y], if vertical < horizontal { vertical } else { horizontal })
}

fn squeezed_axis(value: f64, length: f64) -> (f64, f64) {
    let rest = length - value;
    if value < BAND && value <= rest {
        let scale = (value / BAND - 1.0).exp();
        (BAND * scale, scale)
    } else if rest < BAND {
        let scale = (rest / BAND - 1.0).exp();
        (length - BAND * scale, scale)
    } else {
        (value, 1.0)
    }
}

pub fn visibility(squeeze: f64) -> f64 {
    smooth(clamp((squeeze - 0.08) / 0.17))
}

pub(crate) fn entrance(distance: f64, since: f64) -> f64 {
    let local = (since - distance / FRONT_SPEED) / 0.45;
    if local >= 1.0 {
        1.0
    } else if local <= 0.0 {
        0.0
    } else {
        back_out(local)
    }
}

pub(crate) fn back_out(x: f64) -> f64 {
    let (back, rest) = (1.70158, x - 1.0);
    1.0 + (back + 1.0) * rest * rest * rest + back * rest * rest
}

fn flash(distance: f64, since: f64) -> f64 {
    let away = (since - distance / FRONT_SPEED - 0.18) / 0.14;
    if away.abs() > 28.0 { 0.0 } else { (-away * away).exp() }
}

fn smooth(x: f64) -> f64 {
    x * x * (3.0 - 2.0 * x)
}

fn clamp(x: f64) -> f64 {
    x.clamp(0.0, 1.0)
}

pub fn group(hash: f64) -> u8 {
    ((hash * 6.0) as u8).min(5)
}

fn fraction(x: f64) -> f64 {
    x - x as i64 as f64
}

pub(crate) fn key(row: i64, column: i64) -> i64 {
    row << 32 | i64::from(column as u32)
}

pub(crate) fn hash(row: i64, column: i64) -> f64 {
    let mut hash =
        (row as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ (column as u64).wrapping_mul(0xC2B2_AE3D_27D4_EB4F);
    hash = (hash ^ hash >> 31).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    hash = (hash ^ hash >> 27).wrapping_mul(0x94D0_49BB_1331_11EB);
    hash ^= hash >> 31;
    (hash >> 11) as f64 / (1_u64 << 53) as f64
}

#[cfg(test)]
mod tests {
    use super::hash;

    #[test]
    fn a_place_keeps_its_hash_and_its_mirror_has_another() {
        assert_eq!(hash(3, -7), hash(3, -7));
        assert_ne!(hash(3, -7), hash(-7, 3));
    }
}
