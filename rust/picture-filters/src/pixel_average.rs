use std::panic::{self, AssertUnwindSafe};

use crate::{thread_count_with, valid_rgba_layout};

#[derive(Clone, Copy)]
struct Span {
    start: usize,
    count: usize,
}

#[derive(Clone, Copy)]
struct CellWeight32 {
    size: u32,
    half: u32,
    share: u32,
}

impl CellWeight32 {
    #[inline(always)]
    fn new(size: usize, rounded: bool) -> Self {
        let s = size as u32;
        Self {
            size: s,
            half: if rounded { s / 2 } else { 0 },
            share: if size <= 256 { ((1u32 << 24) / s) + 1 } else { 0 },
        }
    }

    #[inline(always)]
    fn mean_share(self, sum: [u32; 4]) -> [u8; 4] {
        [
            ((sum[0].wrapping_mul(self.share)) >> 24) as u8,
            ((sum[1].wrapping_mul(self.share)) >> 24) as u8,
            ((sum[2].wrapping_mul(self.share)) >> 24) as u8,
            ((sum[3].wrapping_mul(self.share)) >> 24) as u8,
        ]
    }

    #[inline(always)]
    fn mean_div(self, sum: [u32; 4]) -> [u8; 4] {
        [(sum[0] / self.size) as u8, (sum[1] / self.size) as u8, (sum[2] / self.size) as u8, (sum[3] / self.size) as u8]
    }
}

#[derive(Clone, Copy)]
struct CellWeight64 {
    size: u64,
    half: u64,
    share: u64,
}

impl CellWeight64 {
    #[inline(always)]
    fn new(size: usize, rounded: bool) -> Self {
        let s = size as u64;
        Self {
            size: s,
            half: if rounded { s / 2 } else { 0 },
            share: if size <= 256 { ((1u64 << 24) / s) + 1 } else { 0 },
        }
    }

    #[inline(always)]
    fn mean_share(self, sum: [u64; 4]) -> [u8; 4] {
        [
            ((sum[0].wrapping_mul(self.share)) >> 24) as u8,
            ((sum[1].wrapping_mul(self.share)) >> 24) as u8,
            ((sum[2].wrapping_mul(self.share)) >> 24) as u8,
            ((sum[3].wrapping_mul(self.share)) >> 24) as u8,
        ]
    }

    #[inline(always)]
    fn mean_div(self, sum: [u64; 4]) -> [u8; 4] {
        [(sum[0] / self.size) as u8, (sum[1] / self.size) as u8, (sum[2] / self.size) as u8, (sum[3] / self.size) as u8]
    }
}

#[inline(always)]
fn add_px(acc: &mut [u16; 4], px: [u8; 4]) {
    acc[0] += u16::from(px[0]);
    acc[1] += u16::from(px[1]);
    acc[2] += u16::from(px[2]);
    acc[3] += u16::from(px[3]);
}

#[inline(always)]
fn avg_shift(sum: [u16; 4], half: u16, shift: u32) -> [u8; 4] {
    [
        ((sum[0] + half) >> shift) as u8,
        ((sum[1] + half) >> shift) as u8,
        ((sum[2] + half) >> shift) as u8,
        ((sum[3] + half) >> shift) as u8,
    ]
}

#[inline(always)]
fn avg_share(sum: [u16; 4], half: u32, share: u32) -> [u8; 4] {
    [
        (((u32::from(sum[0]) + half).wrapping_mul(share)) >> 24) as u8,
        (((u32::from(sum[1]) + half).wrapping_mul(share)) >> 24) as u8,
        (((u32::from(sum[2]) + half).wrapping_mul(share)) >> 24) as u8,
        (((u32::from(sum[3]) + half).wrapping_mul(share)) >> 24) as u8,
    ]
}

#[inline(always)]
fn fill_direct_n1<const ROWS: usize>(
    rows: [&[[u8; 4]]; ROWS],
    columns: &[Span],
    out_active: &mut [[u8; 4]],
    rounded: bool,
) {
    match ROWS {
        1 => {
            let r0 = rows[0];
            let h = u16::from(rounded);
            for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                let s = column.start;
                if column.count == 1 {
                    *out_px = r0[s];
                } else {
                    let a = r0[s];
                    let b = r0[s + 1];
                    *out_px = [
                        ((u16::from(a[0]) + u16::from(b[0]) + h) >> 1) as u8,
                        ((u16::from(a[1]) + u16::from(b[1]) + h) >> 1) as u8,
                        ((u16::from(a[2]) + u16::from(b[2]) + h) >> 1) as u8,
                        ((u16::from(a[3]) + u16::from(b[3]) + h) >> 1) as u8,
                    ];
                }
            }
        }
        2 => {
            let (r0, r1) = (rows[0], rows[1]);
            let (h0, h1) = if rounded { (1u16, 2u16) } else { (0u16, 0u16) };
            for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                let s = column.start;
                let a = r0[s];
                let b = r1[s];
                let mut sum = [
                    u16::from(a[0]) + u16::from(b[0]),
                    u16::from(a[1]) + u16::from(b[1]),
                    u16::from(a[2]) + u16::from(b[2]),
                    u16::from(a[3]) + u16::from(b[3]),
                ];
                if column.count == 1 {
                    *out_px = avg_shift(sum, h0, 1);
                } else {
                    add_px(&mut sum, r0[s + 1]);
                    add_px(&mut sum, r1[s + 1]);
                    *out_px = avg_shift(sum, h1, 2);
                }
            }
        }
        4 => {
            let [r0, r1, r2, r3] = [rows[0], rows[1], rows[2], rows[3]];
            let (h0, h1) = if rounded { (2u16, 4u16) } else { (0u16, 0u16) };
            for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                let s = column.start;
                let mut sum = [0u16; 4];
                add_px(&mut sum, r0[s]);
                add_px(&mut sum, r1[s]);
                add_px(&mut sum, r2[s]);
                add_px(&mut sum, r3[s]);
                if column.count == 1 {
                    *out_px = avg_shift(sum, h0, 2);
                } else {
                    add_px(&mut sum, r0[s + 1]);
                    add_px(&mut sum, r1[s + 1]);
                    add_px(&mut sum, r2[s + 1]);
                    add_px(&mut sum, r3[s + 1]);
                    *out_px = avg_shift(sum, h1, 3);
                }
            }
        }
        _ => {
            let w0 = CellWeight32::new(ROWS, rounded);
            let w1 = CellWeight32::new(ROWS * 2, rounded);
            for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                let s = column.start;
                let mut sum = [0u16; 4];
                for row in rows {
                    add_px(&mut sum, row[s]);
                }
                if column.count == 1 {
                    *out_px = avg_share(sum, w0.half, w0.share);
                } else {
                    for row in rows {
                        add_px(&mut sum, row[s + 1]);
                    }
                    *out_px = avg_share(sum, w1.half, w1.share);
                }
            }
        }
    }
}

#[inline(always)]
fn fill_direct_share<const ROWS: usize, const NARROW: usize>(
    rows: [&[[u8; 4]]; ROWS],
    columns: &[Span],
    out_active: &mut [[u8; 4]],
    exact_x: bool,
    rounded: bool,
) {
    let w0 = CellWeight32::new(ROWS * NARROW, rounded);
    let (h0, s0) = (w0.half, w0.share);
    if exact_x {
        let len = out_active.len() * NARROW;
        let trimmed = rows.map(|r| &r[..len]);
        for (idx, out_px) in out_active.iter_mut().enumerate() {
            let start = idx * NARROW;
            let mut sum = [0u16; 4];
            for row in trimmed {
                for k in 0..NARROW {
                    add_px(&mut sum, row[start + k]);
                }
            }
            *out_px = avg_share(sum, h0, s0);
        }
        return;
    }
    let w1 = CellWeight32::new(ROWS * (NARROW + 1), rounded);
    let (h1, s1) = (w1.half, w1.share);
    for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
        let start = column.start;
        let mut sum = [0u16; 4];
        for row in rows {
            for k in 0..NARROW {
                add_px(&mut sum, row[start + k]);
            }
        }
        if column.count == NARROW {
            *out_px = avg_share(sum, h0, s0);
        } else {
            for row in rows {
                add_px(&mut sum, row[start + NARROW]);
            }
            *out_px = avg_share(sum, h1, s1);
        }
    }
}

#[inline(always)]
fn fill_direct_rows<const ROWS: usize>(
    rows: [&[[u8; 4]]; ROWS],
    columns: &[Span],
    out_active: &mut [[u8; 4]],
    narrow: usize,
    exact_x: bool,
    rounded: bool,
) {
    match narrow {
        1 => fill_direct_n1::<ROWS>(rows, columns, out_active, rounded),
        2 => fill_direct_share::<ROWS, 2>(rows, columns, out_active, exact_x, rounded),
        3 => fill_direct_share::<ROWS, 3>(rows, columns, out_active, exact_x, rounded),
        _ => unreachable!(),
    }
}

fn fill_line_u16(line: &mut [u16], pixels: &[u8], source_row_bytes: usize, src_active: usize, lines: Span) {
    let first = &pixels[lines.start * source_row_bytes..lines.start * source_row_bytes + src_active];
    for (acc, &byte) in line.iter_mut().zip(first.iter()) {
        *acc = u16::from(byte);
    }
    let mut y = lines.start + 1;
    let end = lines.start + lines.count;
    while y + 1 < end {
        let r0 = &pixels[y * source_row_bytes..y * source_row_bytes + src_active];
        let r1 = &pixels[(y + 1) * source_row_bytes..(y + 1) * source_row_bytes + src_active];
        for ((acc, &b0), &b1) in line.iter_mut().zip(r0.iter()).zip(r1.iter()) {
            *acc += u16::from(b0) + u16::from(b1);
        }
        y += 2;
    }
    if y < end {
        let r0 = &pixels[y * source_row_bytes..y * source_row_bytes + src_active];
        for (acc, &b0) in line.iter_mut().zip(r0.iter()) {
            *acc += u16::from(b0);
        }
    }
}

fn fill_line_u32(line: &mut [u32], pixels: &[u8], source_row_bytes: usize, src_active: usize, lines: Span) {
    let first = &pixels[lines.start * source_row_bytes..lines.start * source_row_bytes + src_active];
    for (acc, &byte) in line.iter_mut().zip(first.iter()) {
        *acc = u32::from(byte);
    }
    let mut y = lines.start + 1;
    let end = lines.start + lines.count;
    while y + 1 < end {
        let r0 = &pixels[y * source_row_bytes..y * source_row_bytes + src_active];
        let r1 = &pixels[(y + 1) * source_row_bytes..(y + 1) * source_row_bytes + src_active];
        for ((acc, &b0), &b1) in line.iter_mut().zip(r0.iter()).zip(r1.iter()) {
            *acc += u32::from(b0) + u32::from(b1);
        }
        y += 2;
    }
    if y < end {
        let r0 = &pixels[y * source_row_bytes..y * source_row_bytes + src_active];
        for (acc, &b0) in line.iter_mut().zip(r0.iter()) {
            *acc += u32::from(b0);
        }
    }
}

fn spans(count: usize, length: usize) -> Option<Vec<Span>> {
    let mut result = Vec::with_capacity(count);
    for index in 0..count {
        let start = ((index as u128 * length as u128) / count as u128) as usize;
        let end = (((index as u128 + 1) * length as u128) / count as u128) as usize;
        let span_count = end.saturating_sub(start).max(1);
        if start.checked_add(span_count)? > length {
            return None;
        }
        result.push(Span { start, count: span_count });
    }
    Some(result)
}

pub fn averaged(pixels: &[u8], source: (usize, usize), target: (usize, usize), rounded: bool) -> Option<Vec<u8>> {
    let src_row = source.0.checked_mul(4)?;
    let dst_row = target.0.checked_mul(4)?;
    if pixels.len() != src_row.checked_mul(source.1)? {
        return None;
    }
    let dst_len = dst_row.checked_mul(target.1)?;
    let mut output = vec![0u8; dst_len];
    if !averaged_into(pixels, source, src_row, &mut output, target, dst_row, rounded) {
        return None;
    }
    Some(output)
}

pub fn averaged_strided(
    pixels: &[u8],
    source: (usize, usize),
    source_row_bytes: usize,
    target: (usize, usize),
    target_row_bytes: usize,
    rounded: bool,
) -> Option<Vec<u8>> {
    if target.0 == 0 || target.1 == 0 || target.0 > target_row_bytes / 4 {
        return None;
    }
    let dst_len = target_row_bytes.checked_mul(target.1)?;
    let mut output = vec![0u8; dst_len];
    if !averaged_into(pixels, source, source_row_bytes, &mut output, target, target_row_bytes, rounded) {
        return None;
    }
    Some(output)
}

pub fn averaged_into(
    pixels: &[u8],
    source: (usize, usize),
    source_row_bytes: usize,
    output: &mut [u8],
    target: (usize, usize),
    target_row_bytes: usize,
    rounded: bool,
) -> bool {
    let threads = thread_count_with(source.0.saturating_mul(source.1), target.1, 1 << 20);
    let mut fill =
        |threads| fill_averaged(pixels, source, source_row_bytes, output, target, target_row_bytes, rounded, threads);
    panic::catch_unwind(AssertUnwindSafe(|| fill(threads))).unwrap_or_else(|_| fill(1))
}

#[allow(clippy::too_many_arguments)]
fn fill_averaged(
    pixels: &[u8],
    source: (usize, usize),
    source_row_bytes: usize,
    output: &mut [u8],
    target: (usize, usize),
    target_row_bytes: usize,
    rounded: bool,
    threads: usize,
) -> bool {
    if !valid_rgba_layout(pixels.len(), source.0, source.1, source_row_bytes)
        || !valid_rgba_layout(output.len(), target.0, target.1, target_row_bytes)
    {
        return false;
    }
    let Some(columns) = spans(target.0, source.0) else { return false };
    let Some(row_spans) = spans(target.1, source.1) else { return false };
    let tallest = source.1 / target.1 + 1;
    let widest = source.0 / target.0 + 1;
    let narrow = (source.0 / target.0).max(1);
    let src_active = source.0 * 4;
    let use_narrow = tallest <= 257 && widest.checked_mul(tallest).is_some_and(|area| area <= (1 << 24));
    let out_rows = &mut output[..target.1 * target_row_bytes];

    if target.0.checked_mul(2) == Some(source.0) && target.1.checked_mul(2) == Some(source.1) {
        let half = if rounded { 2u16 } else { 0u16 };
        let run2 = |start_row: usize, out_chunk: &mut [u8]| {
            for (offset, out_row) in out_chunk.chunks_exact_mut(target_row_bytes).enumerate() {
                let sy = (start_row + offset) * 2;
                let r0 = &pixels[sy * source_row_bytes..sy * source_row_bytes + src_active];
                let r1 = &pixels[(sy + 1) * source_row_bytes..(sy + 1) * source_row_bytes + src_active];
                let out_active = &mut out_row[..target.0 * 4];
                for ((out_px, p0), p1) in out_active.chunks_exact_mut(4).zip(r0.chunks_exact(8)).zip(r1.chunks_exact(8))
                {
                    out_px[0] =
                        ((u16::from(p0[0]) + u16::from(p0[4]) + u16::from(p1[0]) + u16::from(p1[4]) + half) >> 2) as u8;
                    out_px[1] =
                        ((u16::from(p0[1]) + u16::from(p0[5]) + u16::from(p1[1]) + u16::from(p1[5]) + half) >> 2) as u8;
                    out_px[2] =
                        ((u16::from(p0[2]) + u16::from(p0[6]) + u16::from(p1[2]) + u16::from(p1[6]) + half) >> 2) as u8;
                    out_px[3] =
                        ((u16::from(p0[3]) + u16::from(p0[7]) + u16::from(p1[3]) + u16::from(p1[7]) + half) >> 2) as u8;
                }
            }
        };
        if threads <= 1 {
            run2(0, out_rows);
        } else {
            let chunk_rows = target.1.div_ceil(threads);
            std::thread::scope(|scope| {
                for (idx, out_chunk) in out_rows.chunks_mut(chunk_rows * target_row_bytes).enumerate() {
                    let start_row = idx * chunk_rows;
                    scope.spawn(move || run2(start_row, out_chunk));
                }
            });
        }
        return true;
    }

    if target.0.checked_mul(4) == Some(source.0) && target.1.checked_mul(4) == Some(source.1) {
        let half = if rounded { 8u16 } else { 0u16 };
        let run4 = |start_row: usize, out_chunk: &mut [u8]| {
            for (offset, out_row) in out_chunk.chunks_exact_mut(target_row_bytes).enumerate() {
                let sy = (start_row + offset) * 4;
                let r0 = &pixels[sy * source_row_bytes..sy * source_row_bytes + src_active];
                let r1 = &pixels[(sy + 1) * source_row_bytes..(sy + 1) * source_row_bytes + src_active];
                let r2 = &pixels[(sy + 2) * source_row_bytes..(sy + 2) * source_row_bytes + src_active];
                let r3 = &pixels[(sy + 3) * source_row_bytes..(sy + 3) * source_row_bytes + src_active];
                let out_active = &mut out_row[..target.0 * 4];
                for ((((out_px, p0), p1), p2), p3) in out_active
                    .chunks_exact_mut(4)
                    .zip(r0.chunks_exact(16))
                    .zip(r1.chunks_exact(16))
                    .zip(r2.chunks_exact(16))
                    .zip(r3.chunks_exact(16))
                {
                    for ch in 0..4 {
                        let s0 =
                            u16::from(p0[ch]) + u16::from(p0[ch + 4]) + u16::from(p0[ch + 8]) + u16::from(p0[ch + 12]);
                        let s1 =
                            u16::from(p1[ch]) + u16::from(p1[ch + 4]) + u16::from(p1[ch + 8]) + u16::from(p1[ch + 12]);
                        let s2 =
                            u16::from(p2[ch]) + u16::from(p2[ch + 4]) + u16::from(p2[ch + 8]) + u16::from(p2[ch + 12]);
                        let s3 =
                            u16::from(p3[ch]) + u16::from(p3[ch + 4]) + u16::from(p3[ch + 8]) + u16::from(p3[ch + 12]);
                        out_px[ch] = ((s0 + s1 + s2 + s3 + half) >> 4) as u8;
                    }
                }
            }
        };
        if threads <= 1 {
            run4(0, out_rows);
        } else {
            let chunk_rows = target.1.div_ceil(threads);
            std::thread::scope(|scope| {
                for (idx, out_chunk) in out_rows.chunks_mut(chunk_rows * target_row_bytes).enumerate() {
                    let start_row = idx * chunk_rows;
                    scope.spawn(move || run4(start_row, out_chunk));
                }
            });
        }
        return true;
    }

    if use_narrow {
        let upscale_x = source.0 <= target.0;
        let exact_x = source.0 == target.0 * narrow;
        let run = |spans_slice: &[Span], out_chunk: &mut [u8]| {
            let mut line = Vec::new();
            let row_px = |y: usize| -> &[[u8; 4]] {
                pixels[y * source_row_bytes..y * source_row_bytes + src_active].as_chunks::<4>().0
            };
            for (lines, out_row) in spans_slice.iter().zip(out_chunk.chunks_exact_mut(target_row_bytes)) {
                let out_active = out_row[..target.0 * 4].as_chunks_mut::<4>().0;
                if lines.count == 1 && upscale_x {
                    let src_row = row_px(lines.start);
                    for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                        *out_px = src_row[column.start];
                    }
                    continue;
                }
                if narrow <= 3 && lines.count <= 4 {
                    let y = lines.start;
                    match lines.count {
                        1 => fill_direct_rows([row_px(y)], &columns, out_active, narrow, exact_x, rounded),
                        2 => {
                            fill_direct_rows([row_px(y), row_px(y + 1)], &columns, out_active, narrow, exact_x, rounded)
                        }
                        3 => fill_direct_rows(
                            [row_px(y), row_px(y + 1), row_px(y + 2)],
                            &columns,
                            out_active,
                            narrow,
                            exact_x,
                            rounded,
                        ),
                        4 => fill_direct_rows(
                            [row_px(y), row_px(y + 1), row_px(y + 2), row_px(y + 3)],
                            &columns,
                            out_active,
                            narrow,
                            exact_x,
                            rounded,
                        ),
                        _ => unreachable!(),
                    }
                    continue;
                }
                if line.is_empty() {
                    line.resize(src_active, 0u16);
                }
                fill_line_u16(&mut line, pixels, source_row_bytes, src_active, *lines);
                let w0 = CellWeight32::new(lines.count * narrow, rounded);
                let w1 = CellWeight32::new(lines.count * (narrow + 1), rounded);
                if exact_x && w0.share > 0 {
                    for (slice, out_px) in line.chunks_exact(narrow * 4).zip(out_active.iter_mut()) {
                        let mut sum = [w0.half; 4];
                        for px in slice.as_chunks::<4>().0 {
                            sum[0] += u32::from(px[0]);
                            sum[1] += u32::from(px[1]);
                            sum[2] += u32::from(px[2]);
                            sum[3] += u32::from(px[3]);
                        }
                        *out_px = w0.mean_share(sum);
                    }
                } else if w1.share > 0 {
                    for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                        let weight = if column.count == narrow { w0 } else { w1 };
                        let mut sum = [weight.half; 4];
                        let start = column.start * 4;
                        for px in line[start..start + column.count * 4].as_chunks::<4>().0 {
                            sum[0] += u32::from(px[0]);
                            sum[1] += u32::from(px[1]);
                            sum[2] += u32::from(px[2]);
                            sum[3] += u32::from(px[3]);
                        }
                        *out_px = weight.mean_share(sum);
                    }
                } else {
                    for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                        let weight = if column.count == narrow { w0 } else { w1 };
                        let mut sum = [weight.half; 4];
                        let start = column.start * 4;
                        for px in line[start..start + column.count * 4].as_chunks::<4>().0 {
                            sum[0] += u32::from(px[0]);
                            sum[1] += u32::from(px[1]);
                            sum[2] += u32::from(px[2]);
                            sum[3] += u32::from(px[3]);
                        }
                        *out_px = if weight.share > 0 { weight.mean_share(sum) } else { weight.mean_div(sum) };
                    }
                }
            }
        };
        if threads <= 1 {
            run(&row_spans, out_rows);
        } else {
            let chunk_rows = target.1.div_ceil(threads);
            std::thread::scope(|scope| {
                for (sp, out_chunk) in
                    row_spans.chunks(chunk_rows).zip(out_rows.chunks_mut(chunk_rows * target_row_bytes))
                {
                    scope.spawn(move || run(sp, out_chunk));
                }
            });
        }
    } else {
        let run = |spans_slice: &[Span], out_chunk: &mut [u8]| {
            let mut line = vec![0u32; src_active];
            for (lines, out_row) in spans_slice.iter().zip(out_chunk.chunks_exact_mut(target_row_bytes)) {
                fill_line_u32(&mut line, pixels, source_row_bytes, src_active, *lines);
                let w0 = CellWeight64::new(lines.count * narrow, rounded);
                let w1 = CellWeight64::new(lines.count * (narrow + 1), rounded);
                let out_active = out_row[..target.0 * 4].as_chunks_mut::<4>().0;
                if w1.share > 0 {
                    for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                        let weight = if column.count == narrow { w0 } else { w1 };
                        let mut sum = [weight.half; 4];
                        let start = column.start * 4;
                        for px in line[start..start + column.count * 4].as_chunks::<4>().0 {
                            sum[0] += u64::from(px[0]);
                            sum[1] += u64::from(px[1]);
                            sum[2] += u64::from(px[2]);
                            sum[3] += u64::from(px[3]);
                        }
                        *out_px = weight.mean_share(sum);
                    }
                } else {
                    for (column, out_px) in columns.iter().zip(out_active.iter_mut()) {
                        let weight = if column.count == narrow { w0 } else { w1 };
                        let mut sum = [weight.half; 4];
                        let start = column.start * 4;
                        for px in line[start..start + column.count * 4].as_chunks::<4>().0 {
                            sum[0] += u64::from(px[0]);
                            sum[1] += u64::from(px[1]);
                            sum[2] += u64::from(px[2]);
                            sum[3] += u64::from(px[3]);
                        }
                        *out_px = if weight.share > 0 { weight.mean_share(sum) } else { weight.mean_div(sum) };
                    }
                }
            }
        };
        if threads <= 1 {
            run(&row_spans, out_rows);
        } else {
            let chunk_rows = target.1.div_ceil(threads);
            std::thread::scope(|scope| {
                for (sp, out_chunk) in
                    row_spans.chunks(chunk_rows).zip(out_rows.chunks_mut(chunk_rows * target_row_bytes))
                {
                    scope.spawn(move || run(sp, out_chunk));
                }
            });
        }
    }
    true
}
