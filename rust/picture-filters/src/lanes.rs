use crate::parts::share;
use crate::{Ink, swift_max_f32, swift_min_f32, thread_count, valid_rgba_layout};
use std::array::from_fn;

pub const LANES: usize = 8;

const JUST_BELOW_HALF: f32 = 0.499_999_97;
const WHOLE: f32 = 8_388_608.0;

pub type Color = [f32; 3];
pub type Lane<const N: usize = LANES> = [f32; N];
pub type Colors<const N: usize = LANES> = [Lane<N>; 3];

#[inline(always)]
pub fn change<const N: usize>(colors: &mut Colors<N>, step: impl Fn(Color) -> Color) {
    let [red, green, blue] = colors;
    for lane in 0..N {
        [red[lane], green[lane], blue[lane]] = step([red[lane], green[lane], blue[lane]]);
    }
}

#[inline(never)]
pub fn between<const N: usize, const PARTS: usize, const COUNT: usize, const FOUND: usize>(
    table: &[[f32; PARTS]; COUNT],
    values: &Lane<N>,
    parts: [usize; FOUND],
) -> [Lane<N>; FOUND] {
    let (cells, shares) = cells(values, COUNT);
    let mut found = [[0.0; N]; FOUND];
    let mut steps = [[0.0; N]; FOUND];
    for lane in 0..N {
        let cell = cells[lane].min(COUNT - 2);
        let (low, high) = (&table[cell], &table[cell + 1]);
        for (index, part) in parts.into_iter().enumerate() {
            found[index][lane] = low[part];
            steps[index][lane] = high[part];
        }
    }
    for (found, high) in found.iter_mut().zip(&steps) {
        for lane in 0..N {
            found[lane] += (high[lane] - found[lane]) * shares[lane];
        }
    }
    found
}

#[inline(always)]
pub fn cells<const N: usize>(values: &Lane<N>, count: usize) -> ([usize; N], Lane<N>) {
    let (last, cells) = ((count - 1) as f32, (count - 2) as f32);
    let places = values.map(|value| swift_min_f32(1.0, swift_max_f32(0.0, value)) * last);
    let starts = places.map(|place| swift_min_f32(cells, floor_of_positive(place)));
    (starts.map(|start| whole(start) as usize), from_fn(|lane| places[lane] - starts[lane]))
}

#[inline(always)]
pub fn floor(value: f32) -> f32 {
    let whole = WHOLE.copysign(value);
    let near = (value + whole) - whole;
    let below = (if near > value { near - 1.0 } else { near }).copysign(value);
    if value.abs() < WHOLE { below } else { value }
}

#[inline(always)]
fn floor_of_positive(value: f32) -> f32 {
    let near = (value + WHOLE) - WHOLE;
    if near > value { near - 1.0 } else { near }
}

#[inline(always)]
fn whole(value: f32) -> u32 {
    (value + WHOLE).to_bits() & 0x7f_ffff
}

pub fn change_row(line: &mut [Ink], mut step: impl FnMut(&mut Colors, &Lane, usize)) {
    let (groups, rest) = line.as_chunks_mut::<LANES>();
    let first = groups.len() * LANES;
    for (index, group) in groups.iter_mut().enumerate() {
        change_group(group, |colors, alphas| step(colors, alphas, index * LANES));
    }
    if !rest.is_empty() {
        let mut group = [[0.0; 4]; LANES];
        group[..rest.len()].copy_from_slice(rest);
        change_group(&mut group, |colors, alphas| step(colors, alphas, first));
        rest.copy_from_slice(&group[..rest.len()]);
    }
}

#[inline(always)]
fn change_group(group: &mut [Ink; LANES], step: impl FnOnce(&mut Colors, &Lane)) {
    let (mut colors, alphas) = opened(group);
    step(&mut colors, &alphas);
    *group = closed(&colors, &alphas);
}

#[inline(always)]
pub fn are_whole(alphas: &Lane) -> bool {
    alphas.iter().fold(true, |all, alpha| all & (*alpha == 1.0))
}

#[inline(never)]
pub fn opened(group: &[Ink; LANES]) -> (Colors, Lane) {
    let mut colors = [[0.0; LANES]; 3];
    let mut alphas = [0.0; LANES];
    for (half, pixels) in group.as_chunks::<4>().0.iter().enumerate() {
        let [red, green, blue, alpha] = turned(pixels);
        alphas.as_chunks_mut::<4>().0[half] = alpha;
        for (values, part) in colors.iter_mut().zip([red, green, blue]) {
            values.as_chunks_mut::<4>().0[half] = part;
        }
    }
    if !are_whole(&alphas) {
        for values in &mut colors {
            for lane in 0..LANES {
                values[lane] /= alphas[lane];
            }
        }
    }
    (colors, alphas)
}

#[inline(never)]
fn closed(colors: &Colors, alphas: &Lane) -> [Ink; LANES] {
    let [red, green, blue] = *colors;
    let mut parts = [red, green, blue, *alphas];
    if !are_whole(alphas) {
        let whole = alphas.map(|alpha| if alpha > 0.0 { alpha } else { 0.0 });
        for part in &mut parts[..3] {
            for lane in 0..LANES {
                part[lane] = if whole[lane] > 0.0 { part[lane] * whole[lane] } else { 0.0 };
            }
        }
        parts[3] = whole;
    }
    let mut group = [[0.0; 4]; LANES];
    for (half, pixels) in group.as_chunks_mut::<4>().0.iter_mut().enumerate() {
        *pixels = turned(&parts.each_ref().map(|part| part.as_chunks::<4>().0[half]));
    }
    group
}

#[inline(always)]
fn turned(rows: &[Ink; 4]) -> [Ink; 4] {
    from_fn(|column| from_fn(|row| rows[row][column]))
}

pub fn change_bytes<Step: FnMut(&mut Colors, usize, usize)>(
    pixels: &mut [u8],
    layout: (usize, usize, usize),
    step: impl Fn() -> Step + Sync,
) -> bool {
    change_groups(pixels, layout, || {
        let mut step = step();
        move |group, first, row| {
            let (mut colors, whole) = read(group);
            step(&mut colors, first, row);
            *group = written(group, &colors, &whole);
        }
    })
}

pub fn change_groups<Step: FnMut(&mut [u32; LANES], usize, usize)>(
    pixels: &mut [u8],
    (width, height, row_bytes): (usize, usize, usize),
    step: impl Fn() -> Step + Sync,
) -> bool {
    if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
        return false;
    }
    let change = |first_row: usize, rows: &mut [u8]| {
        let mut step = step();
        for (row, line) in (first_row..).zip(rows.chunks_exact_mut(row_bytes)) {
            let (line, _) = line[..width * 4].as_chunks_mut::<4>();
            let (groups, rest) = line.as_chunks_mut::<LANES>();
            let first = groups.len() * LANES;
            for (index, group) in groups.iter_mut().enumerate() {
                let mut packed = group.map(u32::from_le_bytes);
                step(&mut packed, index * LANES, row);
                *group = packed.map(u32::to_le_bytes);
            }
            if !rest.is_empty() {
                let mut packed = from_fn(|lane| rest.get(lane).map_or(0, |pixel| u32::from_le_bytes(*pixel)));
                step(&mut packed, first, row);
                for (pixel, changed) in rest.iter_mut().zip(packed) {
                    *pixel = changed.to_le_bytes();
                }
            }
        }
    };
    let threads = thread_count(width * height, height);
    let rows = &mut pixels[..height * row_bytes];
    if threads == 1 {
        change(0, rows);
        return true;
    }
    let count = height.div_ceil(threads);
    share(rows.chunks_mut(count * row_bytes).enumerate(), |(index, rows)| change(index * count, rows));
    true
}

#[inline(never)]
pub fn read(pixels: &[u32; LANES]) -> (Colors, Lane) {
    let alphas = pixels.map(|pixel| (pixel >> 24) as i32);
    let whole = alphas.map(|alpha| if alpha == 0 { 1.0 } else { alpha as f32 / 255.0 });
    let mut colors = [[0.0; LANES]; 3];
    for (channel, values) in colors.iter_mut().enumerate() {
        for lane in 0..LANES {
            let level = (pixels[lane] >> (8 * channel) & 0xff) as i32;
            values[lane] = (if level < alphas[lane] { level } else { alphas[lane] }) as f32 / 255.0;
        }
        if alphas != [255; LANES] {
            for lane in 0..LANES {
                values[lane] /= whole[lane];
            }
        }
    }
    (colors, whole)
}

#[inline(never)]
fn written(pixels: &[u32; LANES], colors: &Colors, alphas: &Lane) -> [u32; LANES] {
    let mut changed = pixels.map(|pixel| pixel & 0xff00_0000);
    for (channel, values) in colors.iter().enumerate() {
        for lane in 0..LANES {
            changed[lane] |= level(values[lane] * alphas[lane]) << (8 * channel);
        }
    }
    for lane in 0..LANES {
        changed[lane] = if pixels[lane] >> 24 == 0 { 0 } else { changed[lane] };
    }
    changed
}

#[inline(always)]
pub fn level(value: f32) -> u32 {
    whole(floor_of_positive(swift_min_f32(255.0, swift_max_f32(0.0, value * 255.0)) + JUST_BELOW_HALF))
}
