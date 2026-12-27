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
    row.as_chunks::<4>().0.iter().all(|v| v[3] == 255)
}

fn straighten(row: &[u8], target: &mut [u8]) {
    for (&[r, g, b, a], out) in row.as_chunks::<4>().0.iter().zip(target.as_chunks_mut::<4>().0) {
        let reciprocal = RECIPROCALS[a as usize];
        let half = u64::from(a >> 1);
        let channel = |v: u8| (((u64::from(v) * 255 + half) * reciprocal) >> 24).min(255) as u8;
        *out = [channel(r), channel(g), channel(b), a];
    }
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
    let down = i16::from(above) - i16::from(corner);
    let across = i16::from(left) - i16::from(corner);
    let delta = (down + across).abs();
    let other = if across.abs() <= delta { above } else { corner };
    if down.abs() <= across.abs().min(delta) { left } else { other }
}

fn apply(filter: u8, row: &[u8], above: &[u8], out: &mut [u8]) {
    let n = out.len();
    assert_eq!(row.len(), n);
    if filter == 1 {
        out[..4].copy_from_slice(&row[..4]);
        for i in 4..n {
            out[i] = row[i].wrapping_sub(row[i - 4]);
        }
    } else {
        assert_eq!(above.len(), n);
        if filter == 2 {
            for i in 0..n {
                out[i] = row[i].wrapping_sub(above[i]);
            }
        } else {
            for i in 0..4 {
                out[i] = row[i].wrapping_sub(above[i]);
            }
            for i in 4..n {
                out[i] = row[i].wrapping_sub(paeth(row[i - 4], above[i], above[i - 4]));
            }
        }
    }
}

#[inline]
fn cost(value: u8, base: u8) -> u32 {
    u32::from((value.wrapping_sub(base) as i8).unsigned_abs())
}

fn best(row: &[u8], above: &[u8]) -> u8 {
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
            sum[3][j] += cost(v, paeth(a[j], b[j], c[j]));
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
}
