use std::ops::Range;

use super::picture::{Image, Picture};
use super::shade::{Canvas, NoiseRow, byte, floor, hash, mix, smoothstep};

pub const STATES: usize = FIRST_STRIP + STRIPS;

const FIRST_STRIP: usize = 122;
const STRIPS: usize = 120;
const OVERFLOW: f32 = 24.0;
const ROUGH: f32 = 2.2;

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

    fn at(&self, x: f32) -> Option<[f32; 4]> {
        let last = self.upper.len() - 1;
        let across = (x * self.upper.len() as f32 - 0.5).clamp(0.0, last as f32);
        let column = across as usize;
        let (right, part) = ((column + 1).min(last), across - column as f32);
        let corners = [self.upper[column], self.upper[right], self.lower[column], self.lower[right]];
        if corners == [[0; 4]; 4] {
            return None;
        }
        let [upper_left, upper_right, lower_left, lower_right] =
            corners.map(|corner| corner.map(|level| f32::from(level) / 255.0));
        Some([0, 1, 2, 3].map(|channel| {
            let upper = upper_left[channel] * (1.0 - part) + upper_right[channel] * part;
            let lower = lower_left[channel] * (1.0 - part) + lower_right[channel] * part;
            upper + (lower - upper) * self.down
        }))
    }
}

struct Column {
    x: f32,
    strip: usize,
    outside: f32,
    along: f32,
    light: f32,
}

struct Row<'a> {
    beside: f32,
    radius: f32,
    ink: [f32; 4],
    letters: Option<Letters<'a>>,
}

impl Row<'_> {
    fn shade(&self, column: &Column, mask: f32) -> [u8; 4] {
        let distance = (column.outside * column.outside + self.beside * self.beside).sqrt();
        let body = (1.0 - smoothstep(-0.5, 0.5, distance - self.radius)) * mask;
        let shown = self.ink.map(|level| level * body);
        let letters = self.letters.as_ref().filter(|_| (0.0..=1.0).contains(&column.along));
        let Some(text) = letters.and_then(|letters| letters.at(column.along)) else {
            return shown.map(|level| byte(level * 255.0));
        };
        let text = text.map(|level| level * (mask * column.light));
        [0, 1, 2, 3].map(|channel| byte((text[channel] + shown[channel] * (1.0 - text[3])) * 255.0))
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
        let mut start = 0;
        let groups = columns.chunk_by(|left, right| left.strip == right.strip).map(|group| {
            start += group.len();
            (group[0].strip, start - group.len()..start)
        });
        let is_growing = reduced == 0.0 && states.iter().any(|state| state[1] > 0.0);
        Self { states, time, columns: groups.collect(), is_growing, line: f32::NAN, delays: [0.0; STRIPS] }
    }

    fn move_to(&mut self, y: f32) {
        let line = floor(y * 0.5);
        if self.is_growing && line != self.line {
            self.line = line;
            for (strip, (delay, state)) in self.delays.iter_mut().zip(self.states).enumerate() {
                if state[1] > 0.0 {
                    *delay = hash(line + strip as f32) * 0.045;
                }
            }
        }
    }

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
    let columns = (0..count).map(|column| {
        let x = (column as f32 + 0.5) / scale;
        let along = track.caption.map_or(f32::NAN, |caption| (x - caption.left) / caption.width.max(1.0));
        let light = mix(0.35, 1.0, (1.0 - (along - center).abs() / 0.3).max(0.0));
        Column {
            x,
            strip: (x / width * STRIPS as f32).clamp(0.0, 119.0) as usize,
            outside: ((x - width * 0.5).abs() - (width - height) * 0.5).max(0.0),
            along,
            light: if reduced > 0.0 { 1.0 } else { light },
        }
    });
    let columns = columns.collect::<Vec<_>>();
    let flat = span(&columns, |column| column.outside == 0.0);
    let written = span(&columns, |column| (0.0..=1.0).contains(&column.along));
    let mut strips = Strips::new(track, &columns);
    let whole = vec![(0, 0..count)];
    let mut edges = NoiseRow::new(time * 9.0);
    for (row, line) in pixels.chunks_exact_mut(count * 4).enumerate() {
        let y = ((rows - row) as f32 - 0.5) / scale - OVERFLOW;
        let beside = (y - height * 0.5).abs();
        if beside >= height * 0.5 + 0.5 {
            continue;
        }
        let line = line.as_chunks_mut().0;
        let letters = track.caption.and_then(|caption| {
            let up = (y - caption.bottom) / caption.height.max(1.0);
            (0.0..=1.0).contains(&up).then(|| Letters::new(caption.picture, 1.0 - up))
        });
        let shade = Row { beside, radius: height * 0.5, ink: [blue, green, red, 1.0], letters };
        strips.move_to(y);
        let mut start = 0;
        if progress != 0.0 {
            let edge = edge + (edges.at(y * 0.32) - 0.5) * 9.0 * wear;
            let mut waves = NoiseRow::new(y * 1.8 + time * 15.0);
            start = columns.partition_point(|column| column.x - edge <= -ROUGH);
            for (pixel, column) in line[start..].iter_mut().zip(&columns[start..]) {
                let ahead = column.x - edge;
                if ahead >= ROUGH {
                    break;
                }
                let wave = (waves.at(column.x * 1.8 + time * 15.0) - 0.5) * 3.0 * wear;
                *pixel = shade.shade(column, strips.grown(column.strip) * smoothstep(-0.7, 0.7, ahead - wave));
                start += 1;
            }
        }
        let written = if shade.letters.is_some() { written.clone() } else { 0..0 };
        let cuts = [flat.start, flat.end, written.start, written.end];
        for (strip, group) in if strips.is_growing { &strips.columns } else { &whole } {
            let mask = strips.grown(*strip);
            let mut place = group.start.max(start);
            while mask > 0.0 && place < group.end {
                let end = cuts.iter().fold(group.end, |end, cut| if *cut > place { end.min(*cut) } else { end });
                if flat.contains(&place) && !written.contains(&place) {
                    line[place..end].fill(shade.shade(&columns[place], mask));
                } else {
                    let columns = &columns[place..end];
                    line[place..end]
                        .iter_mut()
                        .zip(columns)
                        .for_each(|(pixel, column)| *pixel = shade.shade(column, mask));
                }
                place = end;
            }
        }
    }
    true
}
