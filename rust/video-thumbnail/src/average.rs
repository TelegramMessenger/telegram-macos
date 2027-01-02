use crate::geometry::Layout;
use crate::{Format, Frame};
use std::borrow::Cow;

const LANES: usize = 16;
const NARROW_LINES: usize = (u16::MAX / u8::MAX as u16) as usize;
const NARROW_SQUARES: usize = 13;

pub struct Planes<'a> {
    pub luma: Cow<'a, [u8]>,
    pub chroma: Cow<'a, [u8]>,
    pub alpha: Cow<'a, [u8]>,
}

struct Source<'a> {
    bytes: &'a [u8],
    width: usize,
    height: usize,
}

pub fn planes<'a>(frame: &Frame<'a>, layout: &Layout, parallel: bool) -> Planes<'a> {
    let (luma, rest) = frame.bytes.split_at(frame.width * frame.height);
    let half = (frame.width.div_ceil(2), frame.height.div_ceil(2));
    let (chroma, alpha) = rest.split_at(half.0 * half.1 * 2);
    let full = |bytes| Source { bytes, width: frame.width, height: frame.height };
    let size = (layout.width, layout.height);
    let halved = (layout.width.div_ceil(2), layout.height.div_ceil(2));
    let chroma = || plane::<2>(&Source { bytes: chroma, width: half.0, height: half.1 }, halved, layout, 128);
    let primary = || {
        let luma = plane::<1>(&full(luma), size, layout, 0);
        let alpha = match frame.format {
            Format::VideoRangeAlpha => plane::<1>(&full(alpha), size, layout, 0),
            _ => Cow::default(),
        };
        (luma, alpha)
    };
    if parallel {
        return std::thread::scope(|scope| {
            let other = std::thread::Builder::new().spawn_scoped(scope, chroma);
            let (luma, alpha) = primary();
            let chroma = match other {
                Ok(thread) => thread.join().unwrap(),
                Err(_) => chroma(),
            };
            Planes { luma, chroma, alpha }
        });
    }
    let (luma, alpha) = primary();
    Planes { luma, chroma: chroma(), alpha }
}

fn plane<'a, const E: usize>(
    source: &Source<'a>,
    (columns, rows): (usize, usize),
    layout: &Layout,
    outside: u8,
) -> Cow<'a, [u8]> {
    let ratio = (source.width * source.height) as f64 / (columns * rows) as f64;
    let grid = (ratio.sqrt().round() as usize).max(1);
    if layout.is_separable() {
        separable::<E>(source, (columns, rows), layout, grid)
    } else {
        slanted::<E>(source, (columns, rows), layout, grid, outside).into()
    }
}

fn part(sample: usize, grid: usize) -> f64 {
    (sample / grid) as f64 + ((sample % grid) as f64 + 0.5) / grid as f64
}

fn index(fraction: f64, length: usize) -> usize {
    ((fraction * length as f64) as usize).min(length - 1)
}

fn separable<'a, const E: usize>(
    source: &Source<'a>,
    (columns, rows): (usize, usize),
    layout: &Layout,
    grid: usize,
) -> Cow<'a, [u8]> {
    let turned = layout.is_turned();
    let across: Vec<usize> = (0..columns * grid)
        .map(|sample| {
            let (u, v) = layout.place(layout.across(part(sample, grid), columns), 0.0);
            if turned { index(v, source.height) } else { index(u, source.width) }
        })
        .collect();
    let down: Vec<usize> = (0..rows * grid)
        .map(|sample| {
            let (u, v) = layout.place(0.0, layout.down(part(sample, grid), rows));
            if turned { index(u, source.width) } else { index(v, source.height) }
        })
        .collect();
    let (lines, places) = if turned { (across, down) } else { (down, across) };
    let straight = !turned && places.iter().copied().eq(0..source.width);
    if straight && grid == 1 && lines.iter().copied().eq(0..source.height) {
        return Cow::Borrowed(source.bytes);
    }
    let mut result = vec![0; columns * rows * E];
    let output = result.as_chunks_mut::<E>().0;
    if straight && grid == 2 {
        let pixels = source.bytes.as_chunks::<E>().0.as_chunks::<2>().0;
        let row = |y: usize| &pixels[y * columns..][..columns];
        for (&[a, b], target) in lines.as_chunks::<2>().0.iter().zip(output.chunks_exact_mut(columns)) {
            for ((top, bottom), pixel) in row(a).iter().zip(row(b)).zip(target) {
                for i in 0..E {
                    let sum =
                        u16::from(top[0][i]) + u16::from(top[1][i]) + u16::from(bottom[0][i]) + u16::from(bottom[1][i]);
                    pixel[i] = ((sum + 2) / 4) as u8;
                }
            }
        }
        return result.into();
    }
    let is_dense = places.len() >= source.width / 2;
    if grid == 1 {
        picked(source, &lines, &places, turned, columns, output);
    } else if straight && matches!(grid, 4 | 6 | 8 | 12) {
        match grid {
            4 => box_4x4::<E>(source, &lines, columns, output),
            6 => box_6x6::<E>(source, &lines, columns, output),
            8 => box_8x8::<E>(source, &lines, columns, output),
            _ => box_12x12::<E>(source, &lines, columns, output),
        }
    } else if is_dense && (2..=NARROW_LINES).contains(&grid) {
        Band::new(source, &places, grid).fill(&lines, turned, columns, output);
    } else {
        let pixels = source.bytes.as_chunks::<E>().0;
        let mut column = vec![[0; E]; if is_dense { source.width } else { 0 }];
        let mut sums = vec![[0; E]; places.len() / grid];
        let count = (grid * grid) as u32;
        for (line, group) in lines.chunks_exact(grid).enumerate() {
            sums.fill([0; E]);
            column.fill([0; E]);
            for row in group.iter().map(|&row| &pixels[row * source.width..][..source.width]) {
                if is_dense {
                    for (sum, &value) in column.as_flattened_mut().iter_mut().zip(row.as_flattened()) {
                        *sum += u32::from(value);
                    }
                } else {
                    gather(row, &places, grid, &mut sums);
                }
            }
            if is_dense {
                gather(&column, &places, grid, &mut sums);
            }
            for (place, sums) in sums.iter().enumerate() {
                let at = if turned { place * columns + line } else { line * columns + place };
                output[at] = sums.map(|sum| ((sum + count / 2) / count) as u8);
            }
        }
    }
    result.into()
}

fn gather<T: Copy + Into<u32>, const E: usize>(row: &[[T; E]], places: &[usize], grid: usize, sums: &mut [[u32; E]]) {
    for (sums, places) in sums.iter_mut().zip(places.chunks_exact(grid)) {
        for &x in places {
            for (sum, value) in sums.iter_mut().zip(row[x]) {
                *sum += value.into();
            }
        }
    }
}

fn picked<const E: usize>(
    source: &Source,
    lines: &[usize],
    places: &[usize],
    turned: bool,
    columns: usize,
    output: &mut [[u8; E]],
) {
    let pixels = source.bytes.as_chunks::<E>().0;
    let row = |line: &usize| &pixels[line * source.width..][..source.width];
    if !turned {
        for (target, line) in output.chunks_exact_mut(columns).zip(lines) {
            let row = row(line);
            for (pixel, &x) in target.iter_mut().zip(places) {
                *pixel = row[x];
            }
        }
        return;
    }
    let [mut band, mut spare] = [(); 2].map(|_| vec![[0; E]; source.width * LANES]);
    for (at, lines) in lines.chunks(LANES).enumerate() {
        for (target, line) in band.chunks_exact_mut(source.width).zip(lines) {
            target.copy_from_slice(row(line));
        }
        turn(&mut band, &mut spare);
        let band = band.as_chunks::<LANES>().0;
        for (row, &x) in output.chunks_exact_mut(columns).zip(places) {
            put(&band[x], &mut row[at * LANES..][..lines.len()]);
        }
    }
}

type Lanes<T, const E: usize> = [[T; E]; LANES];

struct Band<'a, const E: usize> {
    pixels: &'a [[u8; E]],
    width: usize,
    places: &'a [usize],
    grid: usize,
    lines: [Vec<[u16; E]>; 2],
    means: Vec<Lanes<u8, E>>,
}

impl<'a, const E: usize> Band<'a, E> {
    fn new(source: &Source<'a>, places: &'a [usize], grid: usize) -> Self {
        Self {
            pixels: source.bytes.as_chunks().0,
            width: source.width,
            places,
            grid,
            lines: [(); 2].map(|_| vec![[0; E]; source.width * LANES]),
            means: vec![[[0; E]; LANES]; (places.len() / grid).next_multiple_of(LANES)],
        }
    }

    fn fill(&mut self, lines: &[usize], turned: bool, columns: usize, output: &mut [[u8; E]]) {
        for (band, lines) in lines.chunks(self.grid * LANES).enumerate() {
            let count = lines.len() / self.grid;
            self.add(lines);
            self.average();
            if turned {
                for (means, row) in self.means.iter().zip(output.chunks_exact_mut(columns)) {
                    put(means, &mut row[band * LANES..][..count]);
                }
                continue;
            }
            for (at, means) in self.means.as_chunks_mut::<LANES>().0.iter_mut().enumerate() {
                turn(means.as_flattened_mut(), [[[0; E]; LANES]; LANES].as_flattened_mut());
                let rows = output[band * LANES * columns..].chunks_exact_mut(columns);
                for (means, row) in means.iter().zip(rows) {
                    let row = &mut row[at * LANES..];
                    let count = row.len().min(LANES);
                    put(means, &mut row[..count]);
                }
            }
        }
    }

    fn add(&mut self, lines: &[usize]) {
        for (group, sums) in lines.chunks_exact(self.grid).zip(self.lines[0].chunks_exact_mut(self.width)) {
            sums.fill([0; E]);
            for &row in group {
                let row = &self.pixels[row * self.width..][..self.width];
                for (sum, &value) in sums.as_flattened_mut().iter_mut().zip(row.as_flattened()) {
                    *sum += u16::from(value);
                }
            }
        }
        let [lines, spare] = &mut self.lines;
        turn(lines, spare);
    }

    fn average(&mut self) {
        let columns = self.lines[0].as_chunks::<LANES>().0;
        let count = self.grid * self.grid;
        let targets = self.means.iter_mut().zip(self.places.chunks_exact(self.grid));
        if self.grid <= NARROW_SQUARES {
            let mean = Mean::new(count);
            for (means, places) in targets {
                let mut sums = [[0u16; E]; LANES];
                for &x in places {
                    for (sum, value) in sums.as_flattened_mut().iter_mut().zip(columns[x].as_flattened()) {
                        *sum += value;
                    }
                }
                for (target, &sum) in means.as_flattened_mut().iter_mut().zip(sums.as_flattened()) {
                    *target = mean.of(sum);
                }
            }
        } else {
            let count = count as u32;
            for (means, places) in targets {
                let mut sums = [[0; E]; LANES];
                for &x in places {
                    for (sum, &value) in sums.as_flattened_mut().iter_mut().zip(columns[x].as_flattened()) {
                        *sum += u32::from(value);
                    }
                }
                *means = sums.map(|sums| sums.map(|sum| ((sum + count / 2) / count) as u8));
            }
        }
    }
}

const EVEN_BYTES: u64 = 0x00FF_00FF_00FF_00FF;
const EVEN_HALF: u32 = 0x00FF_00FF;

#[inline(always)]
fn pair_sum_u64(word: u64) -> u64 {
    (word & EVEN_BYTES) + ((word >> 8) & EVEN_BYTES)
}

#[inline(always)]
fn pair_sum_u32(word: u32) -> u64 {
    u64::from((word & EVEN_HALF) + ((word >> 8) & EVEN_HALF))
}

#[inline(always)]
fn lane_sum4(v: u64) -> u16 {
    ((v & 0xFFFF) + ((v >> 16) & 0xFFFF) + ((v >> 32) & 0xFFFF) + (v >> 48)) as u16
}

fn box_4x4<const E: usize>(source: &Source, lines: &[usize], columns: usize, output: &mut [[u8; E]]) {
    let stride = source.width * E;
    let pixels = source.bytes;
    let out_bytes = output.as_flattened_mut();
    for (group, target) in lines.chunks_exact(4).zip(out_bytes.chunks_exact_mut(columns * E)) {
        let r0 = &pixels[group[0] * stride..][..stride];
        let r1 = &pixels[group[1] * stride..][..stride];
        let r2 = &pixels[group[2] * stride..][..stride];
        let r3 = &pixels[group[3] * stride..][..stride];
        let (c0, _) = r0.as_chunks::<8>();
        let (c1, _) = r1.as_chunks::<8>();
        let (c2, _) = r2.as_chunks::<8>();
        let (c3, _) = r3.as_chunks::<8>();
        if E == 1 {
            let (out_pairs, out_rem) = target.as_chunks_mut::<2>();
            for (dst, (((a, b), c), d)) in out_pairs.iter_mut().zip(c0.iter().zip(c1).zip(c2).zip(c3)) {
                let s = pair_sum_u64(u64::from_le_bytes(*a))
                    + pair_sum_u64(u64::from_le_bytes(*b))
                    + pair_sum_u64(u64::from_le_bytes(*c))
                    + pair_sum_u64(u64::from_le_bytes(*d));
                dst[0] = (((s & 0xFFFF) + ((s >> 16) & 0xFFFF) + 8) >> 4) as u8;
                dst[1] = ((((s >> 32) & 0xFFFF) + (s >> 48) + 8) >> 4) as u8;
            }
            if !out_rem.is_empty() {
                let x = out_pairs.len() * 8;
                let mut sum = 0u16;
                for row in [r0, r1, r2, r3] {
                    sum += u16::from(row[x]) + u16::from(row[x + 1]) + u16::from(row[x + 2]) + u16::from(row[x + 3]);
                }
                out_rem[0] = ((sum + 8) >> 4) as u8;
            }
        } else {
            let (out_px, _) = target.as_chunks_mut::<2>();
            for (dst, (((a, b), c), d)) in out_px.iter_mut().zip(c0.iter().zip(c1).zip(c2).zip(c3)) {
                let (wa, wb, wc, wd) =
                    (u64::from_le_bytes(*a), u64::from_le_bytes(*b), u64::from_le_bytes(*c), u64::from_le_bytes(*d));
                let u = (wa & EVEN_BYTES) + (wb & EVEN_BYTES) + (wc & EVEN_BYTES) + (wd & EVEN_BYTES);
                let v = ((wa >> 8) & EVEN_BYTES)
                    + ((wb >> 8) & EVEN_BYTES)
                    + ((wc >> 8) & EVEN_BYTES)
                    + ((wd >> 8) & EVEN_BYTES);
                dst[0] = ((lane_sum4(u) + 8) >> 4) as u8;
                dst[1] = ((lane_sum4(v) + 8) >> 4) as u8;
            }
        }
    }
}

#[inline(always)]
fn add_row_12_e1(b: &[u8; 12], s01: &mut u64, s2: &mut u64) {
    let w0 = u64::from_le_bytes(*b.first_chunk::<8>().unwrap());
    let w1 = u32::from_le_bytes(*b.last_chunk::<4>().unwrap());
    *s01 += pair_sum_u64(w0);
    *s2 += pair_sum_u32(w1);
}

#[inline(always)]
fn add_row_12_e2(b: &[u8; 12], su: &mut u64, sv: &mut u64) {
    let w0 = u64::from_le_bytes(*b.first_chunk::<8>().unwrap());
    let w1 = u32::from_le_bytes(*b.last_chunk::<4>().unwrap());
    *su += (w0 & EVEN_BYTES) + u64::from(w1 & EVEN_HALF);
    *sv += ((w0 >> 8) & EVEN_BYTES) + u64::from((w1 >> 8) & EVEN_HALF);
}

#[inline(always)]
fn add_4_rows_12_e1(
    r0: &[u8],
    r1: &[u8],
    r2: &[u8],
    r3: &[u8],
    acc: &mut [[u64; 2]],
    add: bool,
) {
    let n = acc.len();
    let c0 = &r0.as_chunks::<12>().0[..n];
    let c1 = &r1.as_chunks::<12>().0[..n];
    let c2 = &r2.as_chunks::<12>().0[..n];
    let c3 = &r3.as_chunks::<12>().0[..n];
    for i in 0..n {
        let (mut s01, mut s2) = if add { (acc[i][0], acc[i][1]) } else { (0, 0) };
        add_row_12_e1(&c0[i], &mut s01, &mut s2);
        add_row_12_e1(&c1[i], &mut s01, &mut s2);
        add_row_12_e1(&c2[i], &mut s01, &mut s2);
        add_row_12_e1(&c3[i], &mut s01, &mut s2);
        acc[i] = [s01, s2];
    }
}

#[inline(always)]
fn add_4_rows_12_e2(
    r0: &[u8],
    r1: &[u8],
    r2: &[u8],
    r3: &[u8],
    acc: &mut [[u64; 2]],
    add: bool,
) {
    let n = acc.len();
    let c0 = &r0.as_chunks::<12>().0[..n];
    let c1 = &r1.as_chunks::<12>().0[..n];
    let c2 = &r2.as_chunks::<12>().0[..n];
    let c3 = &r3.as_chunks::<12>().0[..n];
    for i in 0..n {
        let (mut su, mut sv) = if add { (acc[i][0], acc[i][1]) } else { (0, 0) };
        add_row_12_e2(&c0[i], &mut su, &mut sv);
        add_row_12_e2(&c1[i], &mut su, &mut sv);
        add_row_12_e2(&c2[i], &mut su, &mut sv);
        add_row_12_e2(&c3[i], &mut su, &mut sv);
        acc[i] = [su, sv];
    }
}

fn box_6x6<const E: usize>(source: &Source, lines: &[usize], columns: usize, output: &mut [[u8; E]]) {
    let stride = source.width * E;
    let pixels = source.bytes;
    let mean = Mean::new(36);
    let out_bytes = output.as_flattened_mut();
    let n = if E == 1 { columns / 2 } else { columns };
    let mut acc = vec![[0u64; 2]; n];
    for (group, target) in lines.chunks_exact(6).zip(out_bytes.chunks_exact_mut(columns * E)) {
        let r0 = &pixels[group[0] * stride..][..stride];
        let r1 = &pixels[group[1] * stride..][..stride];
        let r2 = &pixels[group[2] * stride..][..stride];
        let r3 = &pixels[group[3] * stride..][..stride];
        let r4 = &pixels[group[4] * stride..][..stride];
        let r5 = &pixels[group[5] * stride..][..stride];
        if E == 1 {
            add_4_rows_12_e1(r0, r1, r2, r3, &mut acc, false);
            let (out_pairs, out_rem) = target.as_chunks_mut::<2>();
            let c4 = &r4.as_chunks::<12>().0[..n];
            let c5 = &r5.as_chunks::<12>().0[..n];
            for i in 0..n {
                let [mut s01, mut s2] = acc[i];
                add_row_12_e1(&c4[i], &mut s01, &mut s2);
                add_row_12_e1(&c5[i], &mut s01, &mut s2);
                let p0 = (s01 & 0xFFFF) + ((s01 >> 16) & 0xFFFF) + ((s01 >> 32) & 0xFFFF);
                let p1 = (s01 >> 48) + (s2 & 0xFFFF) + ((s2 >> 16) & 0xFFFF);
                out_pairs[i][0] = mean.of(p0 as u16);
                out_pairs[i][1] = mean.of(p1 as u16);
            }
            if !out_rem.is_empty() {
                let x = n * 12;
                let mut sum = 0u16;
                for row in [r0, r1, r2, r3, r4, r5] {
                    for &v in &row[x..x + 6] {
                        sum += u16::from(v);
                    }
                }
                out_rem[0] = mean.of(sum);
            }
        } else {
            add_4_rows_12_e2(r0, r1, r2, r3, &mut acc, false);
            let (out_px, _) = target.as_chunks_mut::<2>();
            let c4 = &r4.as_chunks::<12>().0[..n];
            let c5 = &r5.as_chunks::<12>().0[..n];
            for i in 0..n {
                let [mut su, mut sv] = acc[i];
                add_row_12_e2(&c4[i], &mut su, &mut sv);
                add_row_12_e2(&c5[i], &mut su, &mut sv);
                out_px[i][0] = mean.of(lane_sum4(su));
                out_px[i][1] = mean.of(lane_sum4(sv));
            }
        }
    }
}

fn box_8x8<const E: usize>(source: &Source, lines: &[usize], columns: usize, output: &mut [[u8; E]]) {
    let stride = source.width * E;
    let pixels = source.bytes;
    let out_bytes = output.as_flattened_mut();
    let mut acc = vec![[0u64; 2]; columns];
    for (group, target) in lines.chunks_exact(8).zip(out_bytes.chunks_exact_mut(columns * E)) {
        let rows: [&[u8]; 8] = std::array::from_fn(|k| &pixels[group[k] * stride..][..stride]);
        if E == 1 {
            let mut acc1 = vec![0u64; columns];
            for half in [0usize, 4] {
                let c0 = &rows[half].as_chunks::<8>().0[..columns];
                let c1 = &rows[half + 1].as_chunks::<8>().0[..columns];
                let c2 = &rows[half + 2].as_chunks::<8>().0[..columns];
                let c3 = &rows[half + 3].as_chunks::<8>().0[..columns];
                for i in 0..columns {
                    let s = pair_sum_u64(u64::from_le_bytes(c0[i]))
                        + pair_sum_u64(u64::from_le_bytes(c1[i]))
                        + pair_sum_u64(u64::from_le_bytes(c2[i]))
                        + pair_sum_u64(u64::from_le_bytes(c3[i]));
                    if half == 0 {
                        acc1[i] = s;
                    } else {
                        target[i] = ((lane_sum4(acc1[i] + s) + 32) >> 6) as u8;
                    }
                }
            }
        } else {
            let (out_px, _) = target.as_chunks_mut::<2>();
            for half in [0usize, 4] {
                let c0 = &rows[half].as_chunks::<16>().0[..columns];
                let c1 = &rows[half + 1].as_chunks::<16>().0[..columns];
                let c2 = &rows[half + 2].as_chunks::<16>().0[..columns];
                let c3 = &rows[half + 3].as_chunks::<16>().0[..columns];
                for i in 0..columns {
                    let (mut su, mut sv) = if half == 0 { (0, 0) } else { (acc[i][0], acc[i][1]) };
                    for b in [&c0[i], &c1[i], &c2[i], &c3[i]] {
                        let w0 = u64::from_le_bytes(*b.first_chunk::<8>().unwrap());
                        let w1 = u64::from_le_bytes(*b.last_chunk::<8>().unwrap());
                        su += (w0 & EVEN_BYTES) + (w1 & EVEN_BYTES);
                        sv += ((w0 >> 8) & EVEN_BYTES) + ((w1 >> 8) & EVEN_BYTES);
                    }
                    if half == 0 {
                        acc[i] = [su, sv];
                    } else {
                        out_px[i][0] = ((lane_sum4(su) + 32) >> 6) as u8;
                        out_px[i][1] = ((lane_sum4(sv) + 32) >> 6) as u8;
                    }
                }
            }
        }
    }
}

fn box_12x12<const E: usize>(source: &Source, lines: &[usize], columns: usize, output: &mut [[u8; E]]) {
    let stride = source.width * E;
    let pixels = source.bytes;
    let mean = Mean::new(144);
    let out_bytes = output.as_flattened_mut();
    let n = if E == 1 { columns } else { columns * 2 };
    let mut acc = vec![[0u64; 2]; n];
    for (group, target) in lines.chunks_exact(12).zip(out_bytes.chunks_exact_mut(columns * E)) {
        let rows: [&[u8]; 12] = std::array::from_fn(|k| &pixels[group[k] * stride..][..stride]);
        if E == 1 {
            add_4_rows_12_e1(rows[0], rows[1], rows[2], rows[3], &mut acc, false);
            add_4_rows_12_e1(rows[4], rows[5], rows[6], rows[7], &mut acc, true);
            let c0 = &rows[8].as_chunks::<12>().0[..columns];
            let c1 = &rows[9].as_chunks::<12>().0[..columns];
            let c2 = &rows[10].as_chunks::<12>().0[..columns];
            let c3 = &rows[11].as_chunks::<12>().0[..columns];
            for i in 0..columns {
                let [mut s0, mut s1] = acc[i];
                add_row_12_e1(&c0[i], &mut s0, &mut s1);
                add_row_12_e1(&c1[i], &mut s0, &mut s1);
                add_row_12_e1(&c2[i], &mut s0, &mut s1);
                add_row_12_e1(&c3[i], &mut s0, &mut s1);
                let total = lane_sum4(s0) + ((s1 & 0xFFFF) + ((s1 >> 16) & 0xFFFF)) as u16;
                target[i] = mean.of(total);
            }
        } else {
            add_4_rows_12_e2(rows[0], rows[1], rows[2], rows[3], &mut acc, false);
            add_4_rows_12_e2(rows[4], rows[5], rows[6], rows[7], &mut acc, true);
            add_4_rows_12_e2(rows[8], rows[9], rows[10], rows[11], &mut acc, true);
            let (out_px, _) = target.as_chunks_mut::<2>();
            for i in 0..columns {
                let [a, b] = [acc[i * 2], acc[i * 2 + 1]];
                out_px[i][0] = mean.of(lane_sum4(a[0] + b[0]));
                out_px[i][1] = mean.of(lane_sum4(a[1] + b[1]));
            }
        }
    }
}

struct Mean {
    half: u16,
    scale: u16,
    shift: u32,
}

impl Mean {
    fn new(count: usize) -> Self {
        let shift = count.next_power_of_two().ilog2() - 1;
        Self { half: (count / 2) as u16, scale: (1usize << (16 + shift)).div_ceil(count) as u16, shift }
    }

    #[inline(always)]
    fn of(&self, sum: u16) -> u8 {
        (((u32::from(sum + self.half) * u32::from(self.scale)) >> 16) as u16 >> self.shift) as u8
    }
}

fn put<const E: usize>(lanes: &Lanes<u8, E>, target: &mut [[u8; E]]) {
    match <&mut Lanes<u8, E>>::try_from(&mut *target) {
        Ok(target) => *target = *lanes,
        Err(_) => target.copy_from_slice(&lanes[..target.len()]),
    }
}

fn turn<T: Copy>(rows: &mut [T], spare: &mut [T]) {
    for _ in 0..LANES.ilog2() / 2 {
        join(rows, spare);
        join(spare, rows);
    }
}

fn join<T: Copy>(from: &[T], to: &mut [T]) {
    let (a, b) = from.split_at(from.len() / 2);
    for ((to, a), b) in to.as_chunks_mut::<2>().0.iter_mut().zip(a).zip(b) {
        *to = [*a, *b];
    }
}

fn slanted<const E: usize>(
    source: &Source,
    (columns, rows): (usize, usize),
    layout: &Layout,
    grid: usize,
    outside: u8,
) -> Vec<u8> {
    let pixels = source.bytes.as_chunks::<E>().0;
    let offset = |sample: usize| ((sample % grid) as f64 + 0.5) / grid as f64;
    let across: Vec<(f64, f64)> = (0..columns * grid)
        .map(|sample| layout.across_terms(layout.across((sample / grid) as f64 + offset(sample), columns)))
        .collect();
    let down: Vec<(f64, f64)> = (0..rows * grid)
        .map(|sample| layout.down_terms(layout.down((sample / grid) as f64 + offset(sample), rows)))
        .collect();
    let mut result = Vec::with_capacity(columns * rows * E);
    let inside = 0.0..1.0;
    for down in down.chunks_exact(grid) {
        for across in across.chunks_exact(grid) {
            let (mut sum, mut count) = ([0u32; E], 0u32);
            for &down in down {
                for &across in across {
                    let (u, v) = layout.meet(across, down);
                    if !(inside.contains(&u) && inside.contains(&v)) {
                        continue;
                    }
                    let pixel = pixels[index(v, source.height) * source.width + index(u, source.width)];
                    for (sum, value) in sum.iter_mut().zip(pixel) {
                        *sum += u32::from(value);
                    }
                    count += 1;
                }
            }
            result.extend(sum.map(|sum| (sum + count / 2).checked_div(count).map_or(outside, |mean| mean as u8)));
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::Mean;

    #[test]
    fn narrow_means_are_the_ones_of_a_division() {
        for grid in 2..=super::NARROW_SQUARES {
            let count = grid * grid;
            let mean = Mean::new(count);
            for sum in 0..=255 * count {
                assert_eq!(usize::from(mean.of(sum as u16)), (sum + count / 2) / count, "{sum} of {count}");
            }
        }
    }

    #[test]
    fn fused_straight_boxes_match_exact_division() {
        use super::{Source, box_4x4, box_6x6, box_8x8, box_12x12};
        fn check<const E: usize>(grid: usize, columns: usize, rows: usize) {
            let width = columns * grid;
            let height = rows * grid;
            let bytes: Vec<u8> =
                (0..width * height * E).map(|i| ((i * 97 + (i >> 3) * 31) % 256) as u8).collect();
            let source = Source { bytes: &bytes, width, height };
            let lines: Vec<usize> = (0..height).collect();
            let mut actual = vec![[0u8; E]; columns * rows];
            match grid {
                4 => box_4x4(&source, &lines, columns, &mut actual),
                6 => box_6x6(&source, &lines, columns, &mut actual),
                8 => box_8x8(&source, &lines, columns, &mut actual),
                _ => box_12x12(&source, &lines, columns, &mut actual),
            }
            let count = (grid * grid) as u32;
            for r in 0..rows {
                for c in 0..columns {
                    let mut sums = [0u32; E];
                    for dy in 0..grid {
                        for dx in 0..grid {
                            let idx = ((r * grid + dy) * width + (c * grid + dx)) * E;
                            for ch in 0..E {
                                sums[ch] += u32::from(bytes[idx + ch]);
                            }
                        }
                    }
                    let expected = sums.map(|s| ((s + count / 2) / count) as u8);
                    assert_eq!(actual[r * columns + c], expected, "g={grid} E={E} {columns}x{rows} at ({c},{r})");
                }
            }
        }
        for grid in [4, 6, 8, 12] {
            for columns in [1, 2, 3, 5, 7] {
                check::<1>(grid, columns, 2);
                check::<2>(grid, columns, 2);
            }
        }
    }
}
