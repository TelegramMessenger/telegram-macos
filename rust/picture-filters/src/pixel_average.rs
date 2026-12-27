use crate::parts::share;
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
    fn mean(self, sum: [u32; 4]) -> [u8; 4] {
        if self.share > 0 {
            [
                ((sum[0].wrapping_mul(self.share)) >> 24) as u8,
                ((sum[1].wrapping_mul(self.share)) >> 24) as u8,
                ((sum[2].wrapping_mul(self.share)) >> 24) as u8,
                ((sum[3].wrapping_mul(self.share)) >> 24) as u8,
            ]
        } else {
            [
                (sum[0] / self.size) as u8,
                (sum[1] / self.size) as u8,
                (sum[2] / self.size) as u8,
                (sum[3] / self.size) as u8,
            ]
        }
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
    fn mean(self, sum: [u64; 4]) -> [u8; 4] {
        if self.share > 0 {
            [
                ((sum[0].wrapping_mul(self.share)) >> 24) as u8,
                ((sum[1].wrapping_mul(self.share)) >> 24) as u8,
                ((sum[2].wrapping_mul(self.share)) >> 24) as u8,
                ((sum[3].wrapping_mul(self.share)) >> 24) as u8,
            ]
        } else {
            [
                (sum[0] / self.size) as u8,
                (sum[1] / self.size) as u8,
                (sum[2] / self.size) as u8,
                (sum[3] / self.size) as u8,
            ]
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
    if !valid_rgba_layout(pixels.len(), source.0, source.1, source_row_bytes)
        || !valid_rgba_layout(output.len(), target.0, target.1, target_row_bytes)
    {
        return false;
    }
    let src_active = source.0 * 4;
    let threads = thread_count_with(source.0.saturating_mul(source.1), target.1, 1 << 20);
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
            share(out_rows.chunks_mut(chunk_rows * target_row_bytes).enumerate(), |(idx, out_chunk)| {
                run2(idx * chunk_rows, out_chunk)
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
            share(out_rows.chunks_mut(chunk_rows * target_row_bytes).enumerate(), |(idx, out_chunk)| {
                run4(idx * chunk_rows, out_chunk)
            });
        }
        return true;
    }

    if target.0.checked_mul(3) == Some(source.0) && target.1.checked_mul(3) == Some(source.1) {
        let run = |first: usize, out_chunk: &mut [u8]| {
            let mut line = vec![0u16; src_active];
            let row = |y: usize| &pixels[y * source_row_bytes..][..src_active];
            let half = if rounded { 4 } else { 0 };
            for (offset, out_row) in out_chunk.chunks_exact_mut(target_row_bytes).enumerate() {
                let start = (first + offset) * 3;
                let rows = row(start).iter().zip(row(start + 1)).zip(row(start + 2));
                for (sum, ((&a, &b), &c)) in line.iter_mut().zip(rows) {
                    *sum = u16::from(a) + u16::from(b) + u16::from(c);
                }
                for (dst, src) in out_row.as_chunks_mut::<4>().0.iter_mut().zip(line.as_chunks::<12>().0) {
                    for i in 0..4 {
                        dst[i] = ((src[i] + src[i + 4] + src[i + 8] + half) / 9) as u8;
                    }
                }
            }
        };
        if threads <= 1 {
            run(0, out_rows);
        } else {
            let chunk_rows = target.1.div_ceil(threads);
            share(out_rows.chunks_mut(chunk_rows * target_row_bytes).enumerate(), |(idx, out_chunk)| {
                run(idx * chunk_rows, out_chunk)
            });
        }
        return true;
    }

    let Some(columns) = spans(target.0, source.0) else { return false };
    let Some(row_spans) = spans(target.1, source.1) else { return false };
    let tallest = source.1 / target.1 + 1;
    let widest = source.0 / target.0 + 1;
    let narrow = (source.0 / target.0).max(1);
    let use_narrow = tallest <= 257 && widest.checked_mul(tallest).is_some_and(|area| area <= (1 << 24));
    if use_narrow {
        let run = |spans_slice: &[Span], out_chunk: &mut [u8]| {
            if source.0 <= target.0 && source.1 <= target.1 {
                for (span, row) in spans_slice.iter().zip(out_chunk.chunks_exact_mut(target_row_bytes)) {
                    let start = span.start * source_row_bytes;
                    let input = pixels[start..start + src_active].as_chunks::<4>().0;
                    for (dst, column) in row.as_chunks_mut::<4>().0.iter_mut().zip(&columns) {
                        *dst = input[column.start];
                    }
                }
                return;
            }

            let mut line = vec![0u16; src_active];
            for (lines, out_row) in spans_slice.iter().zip(out_chunk.chunks_exact_mut(target_row_bytes)) {
                line.fill(0);
                for y in lines.start..lines.start + lines.count {
                    let src_row = &pixels[y * source_row_bytes..y * source_row_bytes + src_active];
                    for (acc, &byte) in line.iter_mut().zip(src_row.iter()) {
                        *acc += u16::from(byte);
                    }
                }
                let w0 = CellWeight32::new(lines.count * narrow, rounded);
                let w1 = CellWeight32::new(lines.count * (narrow + 1), rounded);
                let out_active = &mut out_row[..target.0 * 4];
                for (column, out_px) in columns.iter().zip(out_active.chunks_exact_mut(4)) {
                    let weight = if column.count == narrow { w0 } else { w1 };
                    let mut sum = [weight.half; 4];
                    let start = column.start * 4;
                    let slice = &line[start..start + column.count * 4];
                    for px in slice.chunks_exact(4) {
                        sum[0] += u32::from(px[0]);
                        sum[1] += u32::from(px[1]);
                        sum[2] += u32::from(px[2]);
                        sum[3] += u32::from(px[3]);
                    }
                    out_px.copy_from_slice(&weight.mean(sum));
                }
            }
        };
        if threads <= 1 {
            run(&row_spans, out_rows);
        } else {
            let chunk_rows = target.1.div_ceil(threads);
            let parts = row_spans.chunks(chunk_rows).zip(out_rows.chunks_mut(chunk_rows * target_row_bytes));
            share(parts, |(sp, out_chunk)| run(sp, out_chunk));
        }
    } else {
        let run = |spans_slice: &[Span], out_chunk: &mut [u8]| {
            let mut line = vec![0u32; src_active];
            for (lines, out_row) in spans_slice.iter().zip(out_chunk.chunks_exact_mut(target_row_bytes)) {
                line.fill(0);
                for y in lines.start..lines.start + lines.count {
                    let src_row = &pixels[y * source_row_bytes..y * source_row_bytes + src_active];
                    for (acc, &byte) in line.iter_mut().zip(src_row.iter()) {
                        *acc += u32::from(byte);
                    }
                }
                let w0 = CellWeight64::new(lines.count * narrow, rounded);
                let w1 = CellWeight64::new(lines.count * (narrow + 1), rounded);
                let out_active = &mut out_row[..target.0 * 4];
                for (column, out_px) in columns.iter().zip(out_active.chunks_exact_mut(4)) {
                    let weight = if column.count == narrow { w0 } else { w1 };
                    let mut sum = [weight.half; 4];
                    let start = column.start * 4;
                    let slice = &line[start..start + column.count * 4];
                    for px in slice.chunks_exact(4) {
                        sum[0] += u64::from(px[0]);
                        sum[1] += u64::from(px[1]);
                        sum[2] += u64::from(px[2]);
                        sum[3] += u64::from(px[3]);
                    }
                    out_px.copy_from_slice(&weight.mean(sum));
                }
            }
        };
        if threads <= 1 {
            run(&row_spans, out_rows);
        } else {
            let chunk_rows = target.1.div_ceil(threads);
            let parts = row_spans.chunks(chunk_rows).zip(out_rows.chunks_mut(chunk_rows * target_row_bytes));
            share(parts, |(sp, out_chunk)| run(sp, out_chunk));
        }
    }
    true
}
