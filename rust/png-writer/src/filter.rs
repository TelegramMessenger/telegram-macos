const SAMPLE_STEP: usize = 4;

const RECIPROCALS: [u64; 256] = {
    let mut table = [0; 256];
    let mut i = 1;
    while i < 256 {
        table[i] = (1u64 << 24).div_ceil(i as u64);
        i += 1;
    }
    table
};

fn opaque(row: &[u8]) -> bool {
    const ALPHA_MASK: u64 = 0xFF00_0000_FF00_0000;
    let (pairs, rem) = row.as_chunks::<8>();
    let ok = pairs.chunks(8).all(|chunk| {
        chunk.iter().fold(ALPHA_MASK, |acc, &pair| acc & u64::from_le_bytes(pair)) == ALPHA_MASK
    });
    ok && rem.as_chunks::<4>().0.iter().all(|v| v[3] == 0xFF)
}

#[inline]
fn straighten_pixels(row: &[u8], target: &mut [u8]) {
    for (&[r, g, b, a], out) in row.as_chunks::<4>().0.iter().zip(target.as_chunks_mut::<4>().0) {
        let reciprocal = RECIPROCALS[a as usize];
        let half = u64::from(a >> 1);
        let channel = |v: u8| (((u64::from(v) * 255 + half) * reciprocal) >> 24).min(255) as u8;
        *out = [channel(r), channel(g), channel(b), a];
    }
}

fn straighten(row: &[u8], target: &mut [u8]) {
    const ALPHA_MASK: u64 = 0xFF00_0000_FF00_0000;
    let (in_blocks, _) = row.as_chunks::<8>().0.as_chunks::<4>();
    let (out_blocks, _) = target.as_chunks_mut::<8>().0.as_chunks_mut::<4>();
    for (src, dst) in in_blocks.iter().zip(out_blocks) {
        let mut all_opaque = ALPHA_MASK;
        let mut any_visible = 0u64;
        for &pair in src {
            let word = u64::from_le_bytes(pair);
            all_opaque &= word;
            any_visible |= word;
        }
        if all_opaque == ALPHA_MASK {
            *dst = *src;
        } else if any_visible & ALPHA_MASK == 0 {
            *dst = [[0; 8]; 4];
        } else {
            straighten_pixels(src.as_flattened(), dst.as_flattened_mut());
        }
    }
    let tail_offset = in_blocks.len() * 32;
    straighten_pixels(&row[tail_offset..], &mut target[tail_offset..]);
}

pub fn rows(bytes: &[u8], stride: usize, compressed: bool, mut write: impl FnMut(&[u8]) -> Option<()>) -> Option<()> {
    let mut previous = Vec::new();
    let mut current = Vec::new();
    let mut previous_input: &[u8] = &[];
    let mut filtered = Vec::new();
    let mut inputs = bytes.chunks_exact(stride).peekable();
    while let Some(input) = inputs.next() {
        let solid = opaque(input);
        let row = if solid {
            input
        } else {
            current.resize(stride, 0);
            straighten(input, &mut current);
            current.as_slice()
        };
        let above = if previous_input.is_empty() { previous.as_slice() } else { previous_input };
        let filter = if compressed { best(row, above) } else { 0 };
        write(&[filter])?;
        if filter == 0 {
            write(row)?
        } else {
            filtered.resize(stride, 0);
            apply(filter, row, above, &mut filtered);
            write(&filtered)?;
        }
        if compressed {
            if inputs.peek() == Some(&input) {
                let plain = row.chunks(4 * SAMPLE_STEP).all(|sample| sample[..3] == [0; 3]);
                let repeated = if plain {
                    row
                } else {
                    filtered.clear();
                    filtered.resize(stride, 0);
                    &filtered
                };
                while inputs.next_if_eq(&input).is_some() {
                    write(&[if plain { 0 } else { 2 }])?;
                    write(repeated)?;
                }
            }
            if solid {
                previous_input = input;
            } else {
                previous_input = &[];
                std::mem::swap(&mut previous, &mut current);
            }
        }
    }
    Some(())
}

#[inline]
fn paeth(left: u8, above: u8, corner: u8) -> u8 {
    let a = i16::from(left);
    let b = i16::from(above);
    let c = i16::from(corner);
    let down = (b - c).unsigned_abs();
    let across = (a - c).unsigned_abs();
    let delta = (a + b - 2 * c).unsigned_abs();
    if down <= across && down <= delta {
        left
    } else if across <= delta {
        above
    } else {
        corner
    }
}

fn apply(filter: u8, row: &[u8], above: &[u8], out: &mut [u8]) {
    let n = out.len();
    assert_eq!(row.len(), n);
    if filter == 1 {
        out[..4].copy_from_slice(&row[..4]);
        for ((dst, &cur), &left) in out[4..].iter_mut().zip(&row[4..]).zip(&row[..n - 4]) {
            *dst = cur.wrapping_sub(left);
        }
    } else {
        assert_eq!(above.len(), n);
        if filter == 2 {
            for ((dst, &cur), &up) in out.iter_mut().zip(row).zip(above) {
                *dst = cur.wrapping_sub(up);
            }
        } else {
            for ((dst, &cur), &up) in out[..4].iter_mut().zip(&row[..4]).zip(&above[..4]) {
                *dst = cur.wrapping_sub(up);
            }
            let (out_chunks, out_tail) = out[4..].as_chunks_mut::<16>();
            let (cur_chunks, cur_tail) = row[4..].as_chunks::<16>();
            let (left_chunks, left_tail) = row[..n - 4].as_chunks::<16>();
            let (up_chunks, up_tail) = above[4..].as_chunks::<16>();
            let (corner_chunks, corner_tail) = above[..n - 4].as_chunks::<16>();
            for ((((dst, cur), left), up), corner) in
                out_chunks.iter_mut().zip(cur_chunks).zip(left_chunks).zip(up_chunks).zip(corner_chunks)
            {
                for i in 0..16 {
                    dst[i] = cur[i].wrapping_sub(paeth(left[i], up[i], corner[i]));
                }
            }
            for ((((dst, &cur), &left), &up), &corner) in
                out_tail.iter_mut().zip(cur_tail).zip(left_tail).zip(up_tail).zip(corner_tail)
            {
                *dst = cur.wrapping_sub(paeth(left, up, corner));
            }
        }
    }
}

#[inline]
fn cost(value: u8, base: u8) -> u32 {
    u32::from((value.wrapping_sub(base) as i8).unsigned_abs())
}

fn best(row: &[u8], above: &[u8]) -> u8 {
    let rows = row.as_chunks::<4>().0;
    let Some(&first_pixel) = rows.first() else {
        return 0;
    };
    let mut plain = cost(first_pixel[0], 0) + cost(first_pixel[1], 0) + cost(first_pixel[2], 0);
    let mut left = plain;
    if above.is_empty() {
        for pair in rows[1..].chunks_exact(SAMPLE_STEP) {
            let [r, g, b, _] = pair[SAMPLE_STEP - 1];
            let [ar, ag, ab, _] = pair[SAMPLE_STEP - 2];
            plain += cost(r, 0) + cost(g, 0) + cost(b, 0);
            left += cost(r, ar) + cost(g, ag) + cost(b, ab);
        }
        return if plain <= left { 0 } else { 1 };
    }
    let above_pixels = above.as_chunks::<4>().0;
    assert_eq!(above_pixels.len(), rows.len());
    let [b0, b1, b2, _] = above_pixels[0];
    let mut up = cost(first_pixel[0], b0) + cost(first_pixel[1], b1) + cost(first_pixel[2], b2);
    let mut predicted = up;
    for (cur_chunk, up_chunk) in rows[1..].chunks_exact(SAMPLE_STEP).zip(above_pixels[1..].chunks_exact(SAMPLE_STEP)) {
        let [r, g, b, _] = cur_chunk[SAMPLE_STEP - 1];
        let [ar, ag, ab, _] = cur_chunk[SAMPLE_STEP - 2];
        let [br, bg, bb, _] = up_chunk[SAMPLE_STEP - 1];
        let [cr, cg, cb, _] = up_chunk[SAMPLE_STEP - 2];
        plain += cost(r, 0) + cost(g, 0) + cost(b, 0);
        left += cost(r, ar) + cost(g, ag) + cost(b, ab);
        up += cost(r, br) + cost(g, bg) + cost(b, bb);
        predicted += cost(r, paeth(ar, br, cr)) + cost(g, paeth(ag, bg, cg)) + cost(b, paeth(ab, bb, cb));
    }
    let min = plain.min(up).min(left).min(predicted);
    if plain == min {
        0
    } else if up == min {
        2
    } else if left == min {
        1
    } else {
        4
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn repeated_rows_keep_the_plain_filter_on_a_tie() {
        let black = [0, 0, 0, 128, 10, 20, 30, 255];
        let red = [128, 0, 0, 128, 10, 20, 30, 255];
        let input = [black, black, red, red, red, black].concat();
        let mut bytes = Vec::new();
        rows(&input, 8, true, |part| {
            bytes.extend_from_slice(part);
            Some(())
        })
        .unwrap();
        let lines = bytes.as_chunks::<9>().0;
        assert_eq!(lines[1], [0, 0, 0, 0, 128, 10, 20, 30, 255]);
        assert_eq!(lines[3], [2, 0, 0, 0, 0, 0, 0, 0, 0]);
        assert_eq!(lines[4], lines[3]);
        assert_eq!(lines[5], lines[1]);
    }

    #[test]
    fn directional_filters() {
        let mut state = 1u32;
        let mut next = || {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 24) as usize
        };
        let starts: [usize; 768] = std::array::from_fn(|_| next());
        let steps: [usize; 768] = std::array::from_fn(|_| next() % 16);
        for filter in [2, 1, 4] {
            let mut above = Vec::new();
            let mut used = 0;
            for y in 0..256 {
                let mut row = vec![255; 1024];
                for (x, pixel) in row.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                    for (c, v) in pixel[..3].iter_mut().enumerate() {
                        *v = match filter {
                            2 => starts[x * 3 + c] + steps[x * 3 + c] * y,
                            1 => starts[y * 3 + c] + steps[y * 3 + c] * x,
                            _ => x / 8 * 40 + y * 20,
                        } as u8;
                    }
                }
                if y > 0 && best(&row, &above) == filter {
                    used += 1;
                }
                above = row;
            }
            assert!(used > 128, "filter {filter} used on {used} rows");
        }
    }

    #[test]
    fn every_channel_and_alpha() {
        for v in 0..=255u8 {
            for a in 0..=255u8 {
                let mut pixel = [0u8; 4];
                straighten(&[v, 0, v, a], &mut pixel);
                let channel =
                    if a == 0 { 0 } else { ((u32::from(v) * 255 + u32::from(a / 2)) / u32::from(a)).min(255) as u8 };
                assert_eq!(pixel, [channel, 0, channel, a]);
            }
        }
    }

    #[test]
    fn fast_filter_helpers_match_reference() {
        fn ref_paeth(left: u8, above: u8, corner: u8) -> u8 {
            let down = i16::from(above) - i16::from(corner);
            let across = i16::from(left) - i16::from(corner);
            let delta = (down + across).abs();
            let other = if across.abs() <= delta { above } else { corner };
            if down.abs() <= across.abs().min(delta) { left } else { other }
        }
        fn ref_best(row: &[u8], above: &[u8]) -> u8 {
            let mut sum = [[0u32; 4]; 4];
            let rows = row.as_chunks::<4>().0;
            let above = above.as_chunks::<4>().0;
            let first = above.is_empty();
            for i in (0..rows.len()).step_by(SAMPLE_STEP) {
                let current = rows[i];
                let a = if i == 0 { [0; 4] } else { rows[i - 1] };
                let b = if first { [0; 4] } else { above[i] };
                let c = if first || i == 0 { [0; 4] } else { above[i - 1] };
                for j in 0..4 {
                    let v = current[j];
                    sum[0][j] += cost(v, 0);
                    sum[1][j] += cost(v, a[j]);
                    sum[2][j] += cost(v, b[j]);
                    sum[3][j] += cost(v, ref_paeth(a[j], b[j], c[j]));
                }
            }
            let [plain, left, up, predicted] = sum.map(|v| v[0] + v[1] + v[2]);
            let min = plain.min(up).min(left).min(predicted);
            if plain == min {
                0
            } else if up == min {
                2
            } else if left == min {
                1
            } else {
                4
            }
        }
        fn ref_apply(filter: u8, row: &[u8], above: &[u8], out: &mut [u8]) {
            let n = out.len();
            if filter == 1 {
                out[..4].copy_from_slice(&row[..4]);
                for i in 4..n {
                    out[i] = row[i].wrapping_sub(row[i - 4]);
                }
            } else if filter == 2 {
                for i in 0..n {
                    out[i] = row[i].wrapping_sub(above[i]);
                }
            } else {
                for i in 0..4 {
                    out[i] = row[i].wrapping_sub(above[i]);
                }
                for i in 4..n {
                    out[i] = row[i].wrapping_sub(ref_paeth(row[i - 4], above[i], above[i - 4]));
                }
            }
        }
        let edges = [0u8, 1, 2, 63, 64, 127, 128, 129, 191, 192, 253, 254, 255];
        for &a in &edges {
            for &b in &edges {
                for &c in &edges {
                    assert_eq!(paeth(a, b, c), ref_paeth(a, b, c));
                }
            }
        }
        let mut state = 0x1357_9bdfu32;
        let mut next = || {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 24) as u8
        };
        for width in [0usize, 1, 2, 3, 4, 5, 6, 8, 9, 16, 17, 19, 20, 21, 33] {
            let row: Vec<u8> = (0..width * 4).map(|_| next()).collect();
            let above: Vec<u8> = (0..width * 4).map(|_| next()).collect();
            assert_eq!(best(&row, &[]), ref_best(&row, &[]));
            assert_eq!(best(&row, &above), ref_best(&row, &above));
            if width > 0 {
                for filter in [1u8, 2, 4] {
                    let mut actual = vec![0u8; width * 4];
                    let mut expected = vec![0u8; width * 4];
                    apply(filter, &row, &above, &mut actual);
                    ref_apply(filter, &row, &above, &mut expected);
                    assert_eq!(actual, expected, "width={width} filter={filter}");
                }
            }
            let mut solid = vec![255u8; width * 4];
            assert!(opaque(&solid));
            if width > 0 {
                solid[3] = 254;
                assert!(!opaque(&solid));
                solid[3] = 255;
                solid[width * 4 - 1] = 0;
                assert!(!opaque(&solid));
            }
        }
    }

    #[test]
    fn straighten_fast_paths_match_reference() {
        let mut seed = 0x2468_ace1_1357_9bdfu64;
        let mut next = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (seed >> 56) as u8
        };
        let check = |src: &[u8]| {
            let mut actual = vec![0xAAu8; src.len()];
            let mut expected = vec![0xAAu8; src.len()];
            straighten(src, &mut actual);
            straighten_pixels(src, &mut expected);
            assert_eq!(actual, expected, "width={}", src.len() / 4);
        };
        for width in [0usize, 1, 2, 7, 8, 9, 15, 16, 17, 33] {
            let mut src: Vec<u8> = (0..width * 4).map(|_| next()).collect();
            for p in src.as_chunks_mut::<4>().0 {
                p[3] = 255;
            }
            check(&src);
            assert!(opaque(&src));
            for p in src.as_chunks_mut::<4>().0 {
                p[3] = 0;
            }
            check(&src);
            assert_eq!(opaque(&src), width == 0);
            for (i, p) in src.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                p[3] = match i % 10 {
                    0..=7 => 255,
                    8 => 0,
                    _ => 1 + (next() % 254),
                };
            }
            check(&src);
            let mut mixed: Vec<u8> = (0..width * 4).map(|_| next()).collect();
            if width >= 16 {
                for p in mixed[..32].as_chunks_mut::<4>().0 {
                    p[3] = 255;
                }
                for p in mixed[32..64].as_chunks_mut::<4>().0 {
                    p[3] = 0;
                }
                mixed[63] = 128;
            }
            check(&mixed);
        }
    }
}
