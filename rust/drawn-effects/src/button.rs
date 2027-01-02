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

struct LetterCache<'a> {
    picture: Picture<'a>,
    col_start: usize,
    col_end: usize,
    upper_row: usize,
    lower_row: usize,
    upper_norm: Vec<[f32; 4]>,
    lower_norm: Vec<[f32; 4]>,
    upper_any: bool,
    lower_any: bool,
}

impl<'a> LetterCache<'a> {
    fn new(picture: Picture<'a>, col_start: usize, col_end: usize) -> Self {
        let len = col_end.saturating_sub(col_start);
        Self {
            picture,
            col_start,
            col_end,
            upper_row: usize::MAX,
            lower_row: usize::MAX,
            upper_norm: vec![[0.0; 4]; len],
            lower_norm: vec![[0.0; 4]; len],
            upper_any: false,
            lower_any: false,
        }
    }

    fn decode_row(picture: Picture<'a>, col_start: usize, row: usize, dst: &mut [[f32; 4]]) -> bool {
        let src = &picture.rgba[row * picture.width + col_start..][..dst.len()];
        let mut any = 0u32;
        for (out, &px) in dst.iter_mut().zip(src) {
            any |= u32::from_ne_bytes(px);
            *out = [
                NORM[usize::from(px[0])],
                NORM[usize::from(px[1])],
                NORM[usize::from(px[2])],
                NORM[usize::from(px[3])],
            ];
        }
        any != 0
    }

    fn prepare(&mut self, y: f32) -> Option<Letters<'_>> {
        let last = self.picture.height - 1;
        let down_pos = (y * self.picture.height as f32 - 0.5).clamp(0.0, last as f32);
        let row = down_pos as usize;
        let next = (row + 1).min(last);
        let down = down_pos - row as f32;
        if self.col_start >= self.col_end {
            return None;
        }
        if self.upper_row == row && self.lower_row == next {
        } else if self.lower_row == row && self.upper_row != row {
            std::mem::swap(&mut self.upper_norm, &mut self.lower_norm);
            self.upper_row = row;
            self.upper_any = self.lower_any;
            if next == row {
                self.lower_row = row;
                self.lower_any = self.upper_any;
            } else {
                self.lower_row = next;
                self.lower_any = Self::decode_row(self.picture, self.col_start, next, &mut self.lower_norm);
            }
        } else if self.upper_row == next && self.lower_row != next {
            std::mem::swap(&mut self.upper_norm, &mut self.lower_norm);
            self.lower_row = next;
            self.lower_any = self.upper_any;
            self.upper_row = row;
            self.upper_any = Self::decode_row(self.picture, self.col_start, row, &mut self.upper_norm);
        } else {
            self.upper_row = row;
            self.upper_any = Self::decode_row(self.picture, self.col_start, row, &mut self.upper_norm);
            self.lower_row = next;
            if next == row {
                self.lower_any = self.upper_any;
            } else {
                self.lower_any = Self::decode_row(self.picture, self.col_start, next, &mut self.lower_norm);
            }
        }
        let has_ink = if down == 0.0 { self.upper_any } else { self.upper_any || self.lower_any };
        if !has_ink {
            return None;
        }
        let lower = if self.lower_row == self.upper_row {
            &self.upper_norm
        } else {
            &self.lower_norm
        };
        Some(Letters {
            upper: &self.upper_norm,
            lower,
            col_start: self.col_start,
            down,
        })
    }
}

struct Letters<'a> {
    upper: &'a [[f32; 4]],
    lower: &'a [[f32; 4]],
    col_start: usize,
    down: f32,
}

impl Letters<'_> {
    #[inline(always)]
    fn at_sample_flat(&self, column: usize, right: usize, part: f32) -> Option<[f32; 4]> {
        let ul = self.upper[column - self.col_start];
        if part == 0.0 {
            return (ul[3] != 0.0 || ul[0] != 0.0 || ul[1] != 0.0 || ul[2] != 0.0).then_some(ul);
        }
        let ur = self.upper[right - self.col_start];
        if ul == [0.0; 4] && ur == [0.0; 4] {
            return None;
        }
        let inv_part = 1.0 - part;
        Some([
            ul[0] * inv_part + ur[0] * part,
            ul[1] * inv_part + ur[1] * part,
            ul[2] * inv_part + ur[2] * part,
            ul[3] * inv_part + ur[3] * part,
        ])
    }

    #[inline]
    fn at_sample_bilinear(&self, column: usize, right: usize, part: f32) -> Option<[f32; 4]> {
        let c = column - self.col_start;
        let r = right - self.col_start;
        let ul = self.upper[c];
        let ur = self.upper[r];
        let ll = self.lower[c];
        let lr = self.lower[r];
        if (ul[0] == 0.0 && ul[1] == 0.0 && ul[2] == 0.0 && ul[3] == 0.0)
            && (ur[0] == 0.0 && ur[1] == 0.0 && ur[2] == 0.0 && ur[3] == 0.0)
            && (ll[0] == 0.0 && ll[1] == 0.0 && ll[2] == 0.0 && ll[3] == 0.0)
            && (lr[0] == 0.0 && lr[1] == 0.0 && lr[2] == 0.0 && lr[3] == 0.0)
        {
            return None;
        }
        let inv_part = 1.0 - part;
        let down = self.down;
        let u0 = ul[0] * inv_part + ur[0] * part;
        let u1 = ul[1] * inv_part + ur[1] * part;
        let u2 = ul[2] * inv_part + ur[2] * part;
        let u3 = ul[3] * inv_part + ur[3] * part;
        let l0 = ll[0] * inv_part + lr[0] * part;
        let l1 = ll[1] * inv_part + lr[1] * part;
        let l2 = ll[2] * inv_part + lr[2] * part;
        let l3 = ll[3] * inv_part + lr[3] * part;
        Some([
            u0 + (l0 - u0) * down,
            u1 + (l1 - u1) * down,
            u2 + (l2 - u2) * down,
            u3 + (l3 - u3) * down,
        ])
    }

    #[inline(always)]
    fn at_sample(&self, sample: (usize, usize, f32)) -> Option<[f32; 4]> {
        if self.down == 0.0 {
            self.at_sample_flat(sample.0, sample.1, sample.2)
        } else {
            self.at_sample_bilinear(sample.0, sample.1, sample.2)
        }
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

    #[inline(always)]
    fn blend_caption(shown: [f32; 4], text: [f32; 4], scale: f32) -> [u8; 4] {
        let t0 = text[0] * scale;
        let t1 = text[1] * scale;
        let t2 = text[2] * scale;
        let t3 = text[3] * scale;
        let inv_alpha = 1.0 - t3;
        [
            byte((t0 + shown[0] * inv_alpha) * 255.0),
            byte((t1 + shown[1] * inv_alpha) * 255.0),
            byte((t2 + shown[2] * inv_alpha) * 255.0),
            byte((t3 + shown[3] * inv_alpha) * 255.0),
        ]
    }

    #[inline]
    fn shade_body(&self, column: &Column, mask: f32) -> [u8; 4] {
        let body = self.body_at(column.outside) * mask;
        self.ink.map(|level| byte(level * body * 255.0))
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
        Self::blend_caption(shown, text, mask * column.light)
    }
}

struct WaveState {
    row: f32,
    cell: f32,
    left: [f32; 2],
    right: [f32; 2],
}

struct WaveCache {
    entries: [(f32, f32); 256],
}

impl WaveCache {
    fn new() -> Self {
        Self { entries: [(f32::NAN, 0.0); 256] }
    }

    #[inline]
    fn hash(&mut self, n: f32) -> f32 {
        let idx = (n as i32 as usize) & 255;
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

#[derive(Clone)]
struct StripRun {
    range: Range<usize>,
    kind: StripKind,
}

#[derive(Clone, Copy, PartialEq)]
enum StripKind {
    Zero,
    One,
    Active(usize),
}

struct ActiveStrips {
    delays: [f32; STRIPS],
    masks: [f32; STRIPS],
    indices: Vec<usize>,
    line: f32,
}

struct Strips<'a> {
    states: &'a [[f32; 4]],
    time: f32,
    runs: Vec<StripRun>,
    all_one: bool,
    active: Option<Box<ActiveStrips>>,
}

impl<'a> Strips<'a> {
    fn new(track: &Track<'a>, columns: &[Column]) -> Self {
        let [_, time, _, reduced] = track.states[0];
        let states = &track.states[FIRST_STRIP..STATES];
        if reduced != 0.0 {
            return Self { states, time, runs: Vec::new(), all_one: true, active: None };
        }
        let mut kinds = [StripKind::One; STRIPS];
        let mut indices = Vec::new();
        let mut any_non_one = false;
        for (strip, state) in states.iter().enumerate() {
            if state[1] > 0.0 {
                let elapsed = time - state[0];
                if elapsed <= 0.2 {
                    kinds[strip] = StripKind::Zero;
                    any_non_one = true;
                } else if elapsed >= 0.37 {
                } else {
                    kinds[strip] = StripKind::Active(strip);
                    indices.push(strip);
                    any_non_one = true;
                }
            }
        }
        if !any_non_one {
            return Self { states, time, runs: Vec::new(), all_one: true, active: None };
        }
        let mut runs: Vec<StripRun> = Vec::with_capacity(STRIPS);
        let mut start = 0;
        for group in columns.chunk_by(|left, right| left.strip == right.strip) {
            let end = start + group.len();
            let kind = kinds[group[0].strip];
            if let Some(last) = runs.last_mut()
                && last.kind == kind
                && !matches!(kind, StripKind::Active(_))
            {
                last.range.end = end;
            } else {
                runs.push(StripRun { range: start..end, kind });
            }
            start = end;
        }
        let active = if indices.is_empty() {
            None
        } else {
            let mut masks = [1.0f32; STRIPS];
            for (strip, &kind) in kinds.iter().enumerate() {
                if kind == StripKind::Zero {
                    masks[strip] = 0.0;
                }
            }
            Some(Box::new(ActiveStrips { delays: [0.0; STRIPS], masks, indices, line: f32::NAN }))
        };
        Self { states, time, runs, all_one: false, active }
    }

    fn move_to(&mut self, y: f32) {
        let Some(active) = self.active.as_mut() else {
            return;
        };
        let line = floor(y * 0.5);
        if line == active.line {
            return;
        }
        let prev = active.line;
        active.line = line;
        if active.indices.len() <= 32 {
            for &strip in &active.indices {
                let delay = hash(line + strip as f32) * 0.045;
                active.delays[strip] = delay;
                active.masks[strip] = smoothstep(0.2, 0.32, self.time - self.states[strip][0] - delay);
            }
        } else if line == prev - 1.0 && line.abs() < 8_000_000.0 {
            active.delays.copy_within(0..STRIPS - 1, 1);
            active.delays[0] = hash(line) * 0.045;
            for &strip in &active.indices {
                active.masks[strip] = smoothstep(0.2, 0.32, self.time - self.states[strip][0] - active.delays[strip]);
            }
        } else if line == prev + 1.0 && line.abs() < 8_000_000.0 {
            active.delays.copy_within(1..STRIPS, 0);
            active.delays[STRIPS - 1] = hash(line + (STRIPS - 1) as f32) * 0.045;
            for &strip in &active.indices {
                active.masks[strip] = smoothstep(0.2, 0.32, self.time - self.states[strip][0] - active.delays[strip]);
            }
        } else {
            for (strip, delay) in active.delays.iter_mut().enumerate() {
                *delay = hash(line + strip as f32) * 0.045;
            }
            for &strip in &active.indices {
                active.masks[strip] = smoothstep(0.2, 0.32, self.time - self.states[strip][0] - active.delays[strip]);
            }
        }
    }

    #[inline(always)]
    fn grown(&self, strip: usize) -> f32 {
        match self.active.as_deref() {
            Some(active) => active.masks[strip],
            None if self.all_one => 1.0,
            None => {
                let state = self.states[strip];
                if state[1] > 0.0 && self.time - state[0] <= 0.2 { 0.0 } else { 1.0 }
            }
        }
    }

    #[inline(always)]
    fn mask_for(&self, kind: StripKind) -> f32 {
        match (kind, self.active.as_deref()) {
            (StripKind::Zero, _) => 0.0,
            (StripKind::One, _) => 1.0,
            (StripKind::Active(strip), Some(active)) => active.masks[strip],
            (StripKind::Active(_), None) => 1.0,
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

#[inline(always)]
fn intersect(a: Range<usize>, b: Range<usize>) -> Range<usize> {
    let start = a.start.max(b.start);
    let end = a.end.min(b.end);
    if start < end { start..end } else { 0..0 }
}

#[inline(always)]
fn paint_span(
    line: &mut [[u8; 4]],
    columns: &[Column],
    shade: &Row<'_>,
    r_start: usize,
    r_end: usize,
    left_outer: usize,
    left_inner: usize,
    right_inner: usize,
    right_outer: usize,
    written_row: &Range<usize>,
    mask: f32,
) {
    if !written_row.is_empty() {
        let far_left = intersect(r_start..r_end, intersect(0..left_outer, written_row.clone()));
        if !far_left.is_empty() {
            line[far_left.clone()]
                .iter_mut()
                .zip(&columns[far_left])
                .for_each(|(pixel, column)| *pixel = shade.shade(column, mask));
        }
    }
    let left_cap = intersect(r_start..r_end, left_outer..left_inner);
    if !left_cap.is_empty() {
        line[left_cap.clone()]
            .iter_mut()
            .zip(&columns[left_cap])
            .for_each(|(pixel, column)| *pixel = shade.shade(column, mask));
    }
    let inner = intersect(r_start..r_end, left_inner..right_inner);
    if !inner.is_empty() {
        let solid = shade.solid(1.0, mask);
        if written_row.is_empty() {
            line[inner].fill(solid);
        } else {
            let w = intersect(inner.clone(), written_row.clone());
            if w.is_empty() {
                line[inner].fill(solid);
            } else {
                if inner.start < w.start {
                    line[inner.start..w.start].fill(solid);
                }
                let letters = shade.letters.as_ref().unwrap();
                let shown = shade.ink.map(|level| level * mask);
                if letters.down == 0.0 {
                    for (pixel, column) in line[w.clone()].iter_mut().zip(&columns[w.clone()]) {
                        *pixel = match letters.at_sample_flat(column.sample.0, column.sample.1, column.sample.2) {
                            Some(text) => Row::blend_caption(shown, text, mask * column.light),
                            None => solid,
                        };
                    }
                } else {
                    for (pixel, column) in line[w.clone()].iter_mut().zip(&columns[w.clone()]) {
                        *pixel = match letters.at_sample_bilinear(column.sample.0, column.sample.1, column.sample.2) {
                            Some(text) => Row::blend_caption(shown, text, mask * column.light),
                            None => solid,
                        };
                    }
                }
                if w.end < inner.end {
                    line[w.end..inner.end].fill(solid);
                }
            }
        }
    }
    let right_cap = intersect(r_start..r_end, right_inner..right_outer);
    if !right_cap.is_empty() {
        line[right_cap.clone()]
            .iter_mut()
            .zip(&columns[right_cap])
            .for_each(|(pixel, column)| *pixel = shade.shade(column, mask));
    }
    if !written_row.is_empty() {
        let far_right = intersect(r_start..r_end, intersect(right_outer..line.len(), written_row.clone()));
        if !far_right.is_empty() {
            line[far_right.clone()]
                .iter_mut()
                .zip(&columns[far_right])
                .for_each(|(pixel, column)| *pixel = shade.shade(column, mask));
        }
    }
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
    let half_span = (width - height) * 0.5;
    let mid_x = width * 0.5;
    let mut columns = Vec::with_capacity(count);
    for column in 0..count {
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
        columns.push(Column {
            x,
            strip: (x / width * STRIPS as f32).clamp(0.0, 119.0) as usize,
            outside: ((x - mid_x).abs() - half_span).max(0.0),
            along,
            light: if reduced > 0.0 { 1.0 } else { light },
            sample,
        });
    }
    let written = span(&columns, |column| (0.0..=1.0).contains(&column.along));
    let mut letter_cache = track.caption.and_then(|caption| {
        let first = columns.get(written.start)?;
        let last = written.end.checked_sub(1).and_then(|i| columns.get(i))?;
        Some(LetterCache::new(caption.picture, first.sample.0, last.sample.1 + 1))
    });
    let mut strips = Strips::new(track, &columns);
    let radius = height * 0.5;
    let inner_r = (radius - 0.55).max(0.0);
    let inner_sq = if radius > 0.55 { inner_r * inner_r } else { -1.0 };
    let outer_r = radius + 0.55;
    let outer_sq = outer_r * outer_r;
    let mut edges = (progress != 0.0 && wear != 0.0).then(|| NoiseRow::new(time * 9.0));
    let mut wave_cache = (progress != 0.0 && wear != 0.0).then(WaveCache::new);
    let mut wave_state = WaveState { row: f32::NAN, cell: f32::NAN, left: [0.0; 2], right: [0.0; 2] };
    let full_solid = [blue, green, red, 1.0].map(|level| byte(level * 255.0));
    for (row, line) in pixels.chunks_exact_mut(count * 4).enumerate() {
        let y = ((rows - row) as f32 - 0.5) / scale - OVERFLOW;
        let beside = (y - radius).abs();
        if beside >= radius + 0.5 {
            continue;
        }
        let beside_sq = beside * beside;
        let line: &mut [[u8; 4]] = line.as_chunks_mut().0;
        let letters = if let Some(caption) = track.caption {
            let up = (y - caption.bottom) / caption.height.max(1.0);
            if (0.0..=1.0).contains(&up) {
                letter_cache.as_mut().and_then(|cache| cache.prepare(1.0 - up))
            } else {
                None
            }
        } else {
            None
        };
        let shade = Row { beside_sq, radius, inner_sq, outer_sq, ink: [blue, green, red, 1.0], letters };
        let inner_reach = (inner_sq - beside_sq).max(0.0);
        let has_inner = inner_sq >= beside_sq;
        let inner_dx = if has_inner { half_span + inner_reach.sqrt() } else { -1.0 };
        let outer_dx = half_span + (outer_sq - beside_sq).max(0.0).sqrt();
        let left_outer = columns.partition_point(|c| c.x < mid_x - outer_dx);
        let right_outer = left_outer + columns[left_outer..].partition_point(|c| c.x <= mid_x + outer_dx);
        let (left_inner, right_inner) = if has_inner {
            let li = left_outer + columns[left_outer..right_outer].partition_point(|c| c.x < mid_x - inner_dx);
            let ri = li + columns[li..right_outer].partition_point(|c| c.x <= mid_x + inner_dx);
            (li, ri)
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
                let tx = time * 15.0;
                for (pixel, column) in line[start..].iter_mut().zip(&columns[start..]) {
                    let ahead = column.x - edge;
                    if ahead >= ROUGH {
                        break;
                    }
                    let wave = (wave_cache.row(wy, column.x * 1.8 + tx, &mut wave_state) - 0.5) * 3.0 * wear;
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
        let written_row = if shade.letters.is_some() { written.clone() } else { 0..0 };
        let (row_start, row_end) = if written_row.is_empty() {
            (start.max(left_outer), right_outer)
        } else {
            (start.max(left_outer.min(written_row.start)), right_outer.max(written_row.end))
        };
        if row_start >= row_end {
            continue;
        }
        if strips.all_one {
            if row_start == left_outer && written_row.is_empty() {
                if left_outer < left_inner {
                    line[left_outer..left_inner]
                        .iter_mut()
                        .zip(&columns[left_outer..left_inner])
                        .for_each(|(pixel, column)| *pixel = shade.shade_body(column, 1.0));
                }
                if left_inner < right_inner {
                    line[left_inner..right_inner].fill(full_solid);
                }
                if right_inner < right_outer {
                    line[right_inner..right_outer]
                        .iter_mut()
                        .zip(&columns[right_inner..right_outer])
                        .for_each(|(pixel, column)| *pixel = shade.shade_body(column, 1.0));
                }
            } else {
                paint_span(line, &columns, &shade, row_start, row_end, left_outer, left_inner, right_inner, right_outer, &written_row, 1.0);
            }
        } else {
            for run in &strips.runs {
                let r_start = run.range.start.max(row_start);
                let r_end = run.range.end.min(row_end);
                if r_start >= r_end {
                    continue;
                }
                let mask = strips.mask_for(run.kind);
                if mask <= 0.0 {
                    continue;
                }
                paint_span(line, &columns, &shade, r_start, r_end, left_outer, left_inner, right_inner, right_outer, &written_row, mask);
            }
        }
    }
    true
}
