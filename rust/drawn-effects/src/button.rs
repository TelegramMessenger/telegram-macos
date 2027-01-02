use std::ops::Range;

use super::picture::{Image, Picture};
use super::shade::{Canvas, NoiseRow, byte, floor, hash, mix, smoothstep};

pub const STATES: usize = FIRST_STRIP + STRIPS;

const FIRST_STRIP: usize = 122;
const STRIPS: usize = 120;
const OVERFLOW: f32 = 24.0;
const ROUGH: f32 = 2.2;
const NORM: [f32; 256] = {
    let mut table = [0.0; 256];
    let mut i = 0;
    while i < 256 {
        table[i] = i as f32 / 255.0;
        i += 1;
    }
    table
};

#[derive(Clone, Copy)]
pub struct Caption<'a> {
    pub picture: Picture<'a>,
    pub left: f32,
    pub bottom: f32,
    pub width: f32,
    pub height: f32,
}

#[derive(Clone, Copy)]
pub struct Track<'a> {
    pub states: &'a [[f32; 4]],
    pub color: [f32; 3],
    pub canvas: Canvas,
    pub time: f32,
    pub caption: Option<Caption<'a>>,
}

struct Letters<'a> {
    upper: &'a [[u8; 4]],
    lower: &'a [[u8; 4]],
    down: f32,
}

impl<'a> Letters<'a> {
    fn new(picture: Picture<'a>, y: f32) -> Self {
        let last = picture.height - 1;
        let down = (y * picture.height as f32 - 0.5).clamp(0.0, last as f32);
        let row = down as usize;
        let [upper, lower] =
            [row, (row + 1).min(last)].map(|row| &picture.rgba[row * picture.width..][..picture.width]);
        Self { upper, lower, down: down - row as f32 }
    }

    fn at_sample(&self, sample: (usize, usize, f32)) -> Option<[f32; 4]> {
        let (column, right, part) = sample;
        let ul = self.upper[column];
        let ur = self.upper[right];
        let ll = self.lower[column];
        let lr = self.lower[right];
        if (u32::from_ne_bytes(ul) | u32::from_ne_bytes(ur) | u32::from_ne_bytes(ll) | u32::from_ne_bytes(lr)) == 0 {
            return None;
        }
        let inv_part = 1.0 - part;
        let down = self.down;
        Some([0, 1, 2, 3].map(|channel| {
            let upper = NORM[usize::from(ul[channel])] * inv_part + NORM[usize::from(ur[channel])] * part;
            let lower = NORM[usize::from(ll[channel])] * inv_part + NORM[usize::from(lr[channel])] * part;
            upper + (lower - upper) * down
        }))
    }
}

struct Column {
    x: f32,
    strip: usize,
    outside: f32,
    along: f32,
    light: f32,
    sample: (usize, usize, f32),
}

struct Row<'a> {
    beside_sq: f32,
    radius: f32,
    inner_sq: f32,
    outer_sq: f32,
    ink: [f32; 4],
    letters: Option<Letters<'a>>,
}

impl Row<'_> {
    #[inline]
    fn body_at(&self, outside: f32) -> f32 {
        let dist_sq = outside * outside + self.beside_sq;
        if dist_sq <= self.inner_sq {
            1.0
        } else if dist_sq >= self.outer_sq {
            0.0
        } else {
            1.0 - smoothstep(-0.5, 0.5, dist_sq.sqrt() - self.radius)
        }
    }

    #[inline]
    fn solid(&self, body: f32, mask: f32) -> [u8; 4] {
        let body = body * mask;
        self.ink.map(|level| byte(level * body * 255.0))
    }

    #[inline]
    fn shade_inner_caption(&self, letters: &Letters<'_>, shown: [f32; 4], shown_bytes: [u8; 4], column: &Column, mask: f32) -> [u8; 4] {
        let Some(text) = letters.at_sample(column.sample) else {
            return shown_bytes;
        };
        let scale = mask * column.light;
        let text = text.map(|level| level * scale);
        let inv_alpha = 1.0 - text[3];
        [0, 1, 2, 3].map(|channel| byte((text[channel] + shown[channel] * inv_alpha) * 255.0))
    }

    #[inline]
    fn shade(&self, column: &Column, mask: f32) -> [u8; 4] {
        let body = self.body_at(column.outside) * mask;
        let shown = self.ink.map(|level| level * body);
        let Some(letters) = self.letters.as_ref().filter(|_| (0.0..=1.0).contains(&column.along)) else {
            return shown.map(|level| byte(level * 255.0));
        };
        let Some(text) = letters.at_sample(column.sample) else {
            return shown.map(|level| byte(level * 255.0));
        };
        let scale = mask * column.light;
        let text = text.map(|level| level * scale);
        let inv_alpha = 1.0 - text[3];
        [0, 1, 2, 3].map(|channel| byte((text[channel] + shown[channel] * inv_alpha) * 255.0))
    }
}

struct WaveState {
    row: f32,
    cell: f32,
    left: [f32; 2],
    right: [f32; 2],
}

struct WaveCache {
    entries: [(f32, f32); 128],
}

impl WaveCache {
    fn new() -> Self {
        Self { entries: [(f32::NAN, 0.0); 128] }
    }

    #[inline]
    fn hash(&mut self, n: f32) -> f32 {
        let idx = (n as i32 as usize) & 127;
        let entry = &mut self.entries[idx];
        if entry.0 == n {
            entry.1
        } else {
            let value = hash(n);
            *entry = (n, value);
            value
        }
    }

    #[inline]
    fn row(&mut self, y: f32, x: f32, state: &mut WaveState) -> f32 {
        let row = floor(y);
        let down = smoothstep(0.0, 1.0, y - row);
        let upper = row * 57.0;
        let lower = (row + 1.0) * 57.0;
        let cell = floor(x);
        if state.row != row || state.cell != cell {
            if state.row == row && cell == state.cell + 1.0 {
                state.left = state.right;
            } else {
                state.left = [self.hash(cell + upper), self.hash(cell + lower)];
            }
            state.right = [self.hash(cell + 1.0 + upper), self.hash(cell + 1.0 + lower)];
            state.row = row;
            state.cell = cell;
        }
        let across = smoothstep(0.0, 1.0, x - cell);
        let up = mix(state.left[0], state.right[0], across);
        let lo = mix(state.left[1], state.right[1], across);
        mix(up, lo, down)
    }
}

struct Strips<'a> {
    states: &'a [[f32; 4]],
    time: f32,
    columns: Vec<(usize, Range<usize>)>,
    is_growing: bool,
    line: f32,
    delays: [f32; STRIPS],
}

impl<'a> Strips<'a> {
    fn new(track: &Track<'a>, columns: &[Column]) -> Self {
        let [_, time, _, reduced] = track.states[0];
        let states = &track.states[FIRST_STRIP..STATES];
        let is_growing = reduced == 0.0 && states.iter().any(|state| state[1] > 0.0);
        let columns = if is_growing {
            let mut start = 0;
            columns
                .chunk_by(|left, right| left.strip == right.strip)
                .map(|group| {
                    start += group.len();
                    (group[0].strip, start - group.len()..start)
                })
                .collect()
        } else {
            Vec::new()
        };
        Self { states, time, columns, is_growing, line: f32::NAN, delays: [0.0; STRIPS] }
    }

    fn move_to(&mut self, y: f32) {
        if !self.is_growing {
            return;
        }
        let line = floor(y * 0.5);
        if line == self.line {
            return;
        }
        let prev = self.line;
        self.line = line;
        if line == prev - 1.0 && line.abs() < 8_000_000.0 {
            self.delays.copy_within(0..STRIPS - 1, 1);
            self.delays[0] = hash(line) * 0.045;
        } else if line == prev + 1.0 && line.abs() < 8_000_000.0 {
            self.delays.copy_within(1..STRIPS, 0);
            self.delays[STRIPS - 1] = hash(line + (STRIPS - 1) as f32) * 0.045;
        } else {
            for (strip, delay) in self.delays.iter_mut().enumerate() {
                *delay = hash(line + strip as f32) * 0.045;
            }
        }
    }

    #[inline(always)]
    fn grown(&self, strip: usize) -> f32 {
        let state = self.states[strip];
        if self.is_growing && state[1] > 0.0 {
            smoothstep(0.2, 0.32, self.time - state[0] - self.delays[strip])
        } else {
            1.0
        }
    }
}

fn shimmer(time: f32) -> f32 {
    let turns = time / 1.6;
    let phase = turns - turns.floor();
    let (mut low, mut high) = (0.0, 1.0);
    for _ in 0..10 {
        let t = (low + high) * 0.5;
        let rest = 1.0 - t;
        if 3.0 * rest * t * t * 0.58 + 3.0 * rest * rest * t * 0.42 + t * t * t < phase {
            low = t;
        } else {
            high = t;
        }
    }
    mix(-0.3, 1.3, smoothstep(0.0, 1.0, (low + high) * 0.5))
}

fn span(columns: &[Column], is_inside: impl Fn(&Column) -> bool) -> Range<usize> {
    let start = columns.iter().position(&is_inside).unwrap_or(columns.len());
    start..start + columns[start..].iter().take_while(|column| is_inside(column)).count()
}

pub fn draw_track(track: &Track) -> Option<Image> {
    let (width, height) = track.canvas.pixels()?;
    let mut pixels = vec![0; width * height * 4];
    draw_track_into(track, &mut pixels).then_some(Image { width, height, pixels })
}

pub fn draw_track_into(track: &Track, pixels: &mut [u8]) -> bool {
    let Some((count, rows)) = track.canvas.pixels() else {
        return false;
    };
    if track.states.len() < STATES || pixels.len() != count * rows * 4 {
        return false;
    }
    pixels.fill(0);
    let Canvas { width, height, scale } = track.canvas;
    let ([edge, time, progress, reduced], height) = (track.states[0], height - OVERFLOW * 2.0);
    let [red, green, blue] = track.color;
    let (wear, center) = ((1.0 - reduced) * smoothstep(0.0, 0.03, progress), shimmer(track.time));
    let cap_last = track.caption.map_or(0, |caption| caption.picture.width - 1);
    let cap_len = track.caption.map_or(0.0, |caption| caption.picture.width as f32);
    let columns = (0..count).map(|column| {
        let x = (column as f32 + 0.5) / scale;
        let along = track.caption.map_or(f32::NAN, |caption| (x - caption.left) / caption.width.max(1.0));
        let light = mix(0.35, 1.0, (1.0 - (along - center).abs() / 0.3).max(0.0));
        let sample = if (0.0..=1.0).contains(&along) {
            let across = (along * cap_len - 0.5).clamp(0.0, cap_last as f32);
            let col = across as usize;
            (col, (col + 1).min(cap_last), across - col as f32)
        } else {
            (0, 0, 0.0)
        };
        Column {
            x,
            strip: (x / width * STRIPS as f32).clamp(0.0, 119.0) as usize,
            outside: ((x - width * 0.5).abs() - (width - height) * 0.5).max(0.0),
            along,
            light: if reduced > 0.0 { 1.0 } else { light },
            sample,
        }
    });
    let columns = columns.collect::<Vec<_>>();
    let flat = span(&columns, |column| column.outside == 0.0);
    let written = span(&columns, |column| (0.0..=1.0).contains(&column.along));
    let mut strips = Strips::new(track, &columns);
    let whole = [(0, 0..count)];
    let radius = height * 0.5;
    let inner_r = (radius - 0.55).max(0.0);
    let inner_sq = if radius > 0.55 { inner_r * inner_r } else { -1.0 };
    let outer_r = radius + 0.55;
    let outer_sq = outer_r * outer_r;
    let mut edges = (progress != 0.0 && wear != 0.0).then(|| NoiseRow::new(time * 9.0));
    let mut wave_cache = (progress != 0.0 && wear != 0.0).then(WaveCache::new);
    let mut wave_state = WaveState { row: f32::NAN, cell: f32::NAN, left: [0.0; 2], right: [0.0; 2] };
    let half_span = (width - height) * 0.5;
    let mid_x = width * 0.5;
    for (row, line) in pixels.chunks_exact_mut(count * 4).enumerate() {
        let y = ((rows - row) as f32 - 0.5) / scale - OVERFLOW;
        let beside = (y - radius).abs();
        if beside >= radius + 0.5 {
            continue;
        }
        let beside_sq = beside * beside;
        let line = line.as_chunks_mut().0;
        let letters = track.caption.and_then(|caption| {
            let up = (y - caption.bottom) / caption.height.max(1.0);
            (0.0..=1.0).contains(&up).then(|| Letters::new(caption.picture, 1.0 - up))
        });
        let shade = Row { beside_sq, radius, inner_sq, outer_sq, ink: [blue, green, red, 1.0], letters };
        let inner_reach = (inner_sq - beside_sq).max(0.0);
        let has_inner = inner_sq >= beside_sq;
        let inner_dx = if has_inner { half_span + inner_reach.sqrt() } else { -1.0 };
        let outer_dx = half_span + (outer_sq - beside_sq).max(0.0).sqrt();
        let left_outer = columns.partition_point(|c| c.x < mid_x - outer_dx);
        let right_outer = columns.partition_point(|c| c.x <= mid_x + outer_dx);
        let (left_inner, right_inner) = if has_inner {
            (
                columns.partition_point(|c| c.x < mid_x - inner_dx),
                columns.partition_point(|c| c.x <= mid_x + inner_dx),
            )
        } else {
            (right_outer, right_outer)
        };
        strips.move_to(y);
        let mut start = 0;
        if progress != 0.0 {
            let edge_offset = edges.as_mut().map_or(0.0, |edges| (edges.at(y * 0.32) - 0.5) * 9.0 * wear);
            let edge = edge + edge_offset;
            start = columns.partition_point(|column| column.x - edge <= -ROUGH);
            if let Some(wave_cache) = wave_cache.as_mut() {
                let wy = y * 1.8 + time * 15.0;
                for (pixel, column) in line[start..].iter_mut().zip(&columns[start..]) {
                    let ahead = column.x - edge;
                    if ahead >= ROUGH {
                        break;
                    }
                    let wave = (wave_cache.row(wy, column.x * 1.8 + time * 15.0, &mut wave_state) - 0.5) * 3.0 * wear;
                    *pixel = shade.shade(column, strips.grown(column.strip) * smoothstep(-0.7, 0.7, ahead - wave));
                    start += 1;
                }
            } else {
                for (pixel, column) in line[start..].iter_mut().zip(&columns[start..]) {
                    let ahead = column.x - edge;
                    if ahead >= ROUGH {
                        break;
                    }
                    *pixel = shade.shade(column, strips.grown(column.strip) * smoothstep(-0.7, 0.7, ahead));
                    start += 1;
                }
            }
        }
        let written = if shade.letters.is_some() { written.clone() } else { 0..0 };
        let cuts = [flat.start, flat.end, written.start, written.end, left_outer, left_inner, right_inner, right_outer];
        let groups: &[(usize, Range<usize>)] = if strips.is_growing { &strips.columns } else { &whole };
        for (strip, group) in groups {
            let mask = strips.grown(*strip);
            let mut place = group.start.max(start);
            while mask > 0.0 && place < group.end {
                let end = cuts.iter().fold(group.end, |end, cut| if *cut > place { end.min(*cut) } else { end });
                if !written.contains(&place) {
                    if place >= left_inner && place < right_inner {
                        line[place..end].fill(shade.solid(1.0, mask));
                    } else if place < left_outer || place >= right_outer {
                    } else {
                        line[place..end]
                            .iter_mut()
                            .zip(&columns[place..end])
                            .for_each(|(pixel, column)| *pixel = shade.shade(column, mask));
                    }
                } else if place >= left_inner && place < right_inner {
                    let letters = shade.letters.as_ref().unwrap();
                    let shown = shade.ink.map(|level| level * mask);
                    let shown_bytes = shown.map(|level| byte(level * 255.0));
                    line[place..end]
                        .iter_mut()
                        .zip(&columns[place..end])
                        .for_each(|(pixel, column)| *pixel = shade.shade_inner_caption(letters, shown, shown_bytes, column, mask));
                } else {
                    line[place..end]
                        .iter_mut()
                        .zip(&columns[place..end])
                        .for_each(|(pixel, column)| *pixel = shade.shade(column, mask));
                }
                place = end;
            }
        }
    }
    true
}
