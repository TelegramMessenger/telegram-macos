use crate::gift_pattern::{Lattice, MARGIN, Motion, back_out, entrance, group, hash, key, squeezed, visibility};
use std::f64::consts::PI;

pub const EMOJI_LAG: [f64; 2] = [0.04, 0.26];
pub const EMOJI_SIDE: f64 = 38.0;

const EMOJI: Lattice = Lattice { step: [86.0, 70.0], velocity: [-3.5, -5.5], orbit: [3.0, 10.0], margin: MARGIN };

#[derive(Clone, Debug, PartialEq)]
pub struct Set {
    pub at: f64,
    pub files: Vec<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame<'a> {
    pub size: [f64; 2],
    pub reveal_center: [f64; 2],
    pub time: f64,
    pub born_at: f64,
    pub offset: [f64; 2],
    pub motion: &'a Motion,
    pub sets: &'a [Set],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Emoji {
    pub key: i64,
    pub file: Option<[u32; 2]>,
    pub point: [f64; 2],
    pub scale: f64,
    pub degrees: f64,
    pub opacity: f32,
    pub group: u8,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StillEmoji {
    pub index: u32,
    pub point: [f64; 2],
    pub side: f64,
    pub degrees: f64,
    pub group: u8,
}

struct Cell {
    row: i64,
    column: i64,
    hash: f64,
    point: [f64; 2],
    side: f64,
    degrees: f64,
}

pub fn place(frame: &Frame) -> Option<Vec<Emoji>> {
    let pairs = [frame.size, frame.reveal_center, frame.offset, [frame.time, frame.born_at]];
    let is_usable = pairs.as_flattened().iter().all(|value| value.is_finite())
        && frame.size.iter().all(|side| *side > 0.0)
        && frame.motion.is_finite()
        && frame.sets.iter().all(|set| set.at.is_finite());
    let first = frame.sets.first().filter(|_| is_usable)?;
    let since = frame.time - frame.born_at;
    let mut placed = Vec::new();
    each_cell(frame.size, frame.time, frame.offset, frame.motion, |cell| {
        let (point, squeeze) = squeezed(cell.point, frame.size);
        let alpha = visibility(squeeze);
        let distance = (point[0] - frame.reveal_center[0]).hypot(point[1] - frame.reveal_center[1]);
        let enter = entrance(distance, since);
        if alpha > 0.0 && enter > 0.01 {
            let (file, pop) = cell.shown(first, &frame.sets[1..], frame.time);
            placed.push(Emoji {
                key: key(cell.row, cell.column),
                file: file.map(|(set, index, _)| [set, index]),
                point,
                scale: cell.side * (squeeze * enter * pop),
                degrees: cell.degrees,
                opacity: alpha as f32,
                group: group(cell.hash),
            });
        }
    })?;
    Some(placed)
}

pub fn still(size: [f64; 2], files: usize) -> Option<Vec<StillEmoji>> {
    let mut placed = Vec::new();
    if files == 0 {
        return Some(placed);
    }
    if !size.iter().all(|side| side.is_finite()) {
        return None;
    }
    each_cell(size, 0.0, [0.0; 2], &Motion::default(), |cell| {
        placed.push(StillEmoji {
            index: cell.index(files),
            point: cell.point,
            side: cell.side * EMOJI_SIDE,
            degrees: cell.degrees,
            group: group(cell.hash),
        });
    })?;
    Some(placed)
}

fn each_cell(size: [f64; 2], time: f64, offset: [f64; 2], motion: &Motion, mut found: impl FnMut(Cell)) -> Option<()> {
    let cells = EMOJI.cells(size, time, offset, motion)?;
    for row in cells.rows() {
        let size = if row.index % 2 == 0 { 1.3 } else { 0.9 };
        for column in row.columns[0]..=row.columns[1] {
            let hash = hash(row.index, column);
            let ([x, y], phase) = (cells.point(&row, column, hash), hash * 2.0 * PI);
            found(Cell {
                row: row.index,
                column,
                hash,
                point: [x, y + 3.0 * (time * 0.45 + phase).sin()],
                side: size * (0.92 + 0.16 * hash),
                degrees: (hash - 0.5) * 26.0 + 4.0 * (time * 0.3 + phase).sin(),
            });
        }
    }
    Some(())
}

type File = Option<(u32, u32, i64)>;

impl Cell {
    fn index(&self, files: usize) -> u32 {
        (self.column - (self.row - (self.row & 1)) / 2 - self.row).rem_euclid(files as i64) as u32
    }

    fn pick(&self, set: &Set, number: u32) -> File {
        let index = (!set.files.is_empty()).then(|| self.index(set.files.len()))?;
        Some((number, index, set.files[index as usize]))
    }

    fn shown(&self, first: &Set, later: &[Set], time: f64) -> (File, f64) {
        let (mut shown, mut grown, mut leaving) = (self.pick(first, 0), 1.0, None);
        for (number, set) in (1..).zip(later) {
            let next = self.pick(set, number);
            if next.map(|file| file.2) == shown.map(|file| file.2) {
                continue;
            }
            let local = ((time - set.at - self.hash * 0.3) / 0.45).clamp(0.0, 1.0);
            let left = grown * (1.0 - local / 0.4).max(0.0);
            leaving = (left > 0.01).then_some((shown, left));
            shown = next;
            grown = if local < 0.3 { 0.0 } else { back_out((local - 0.3) / 0.7) };
        }
        if grown <= 0.01 { leaving.unwrap_or((shown, grown)) } else { (shown, grown) }
    }
}
