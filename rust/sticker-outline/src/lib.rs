#![forbid(unsafe_code)]

const MAX_SIDE: usize = 256;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[inline]
fn is_filled(filled: &[u64], words: usize, side: usize, px: usize, py: usize) -> bool {
    px < side && ((filled[py * words + (px >> 6)] >> (px & 63)) & 1) != 0
}

#[inline]
fn pack_block(block: &[[u8; 4]], threshold: u8) -> u64 {
    let mut mask = 0u64;
    if threshold == 127 {
        let (full8, tail) = block.as_chunks::<8>();
        for (k, chunk) in full8.iter().enumerate() {
            let byte = (chunk[0][3] >> 7)
                | ((chunk[1][3] >> 7) << 1)
                | ((chunk[2][3] >> 7) << 2)
                | ((chunk[3][3] >> 7) << 3)
                | ((chunk[4][3] >> 7) << 4)
                | ((chunk[5][3] >> 7) << 5)
                | ((chunk[6][3] >> 7) << 6)
                | ((chunk[7][3] >> 7) << 7);
            mask |= u64::from(byte) << (k * 8);
        }
        if !tail.is_empty() {
            let mut byte = 0u8;
            for (b, px) in tail.iter().enumerate() {
                byte |= (px[3] >> 7) << b;
            }
            mask |= u64::from(byte) << (full8.len() * 8);
        }
        return mask;
    }
    let (full8, tail) = block.as_chunks::<8>();
    for (k, chunk) in full8.iter().enumerate() {
        let byte = u8::from(chunk[0][3] > threshold)
            | (u8::from(chunk[1][3] > threshold) << 1)
            | (u8::from(chunk[2][3] > threshold) << 2)
            | (u8::from(chunk[3][3] > threshold) << 3)
            | (u8::from(chunk[4][3] > threshold) << 4)
            | (u8::from(chunk[5][3] > threshold) << 5)
            | (u8::from(chunk[6][3] > threshold) << 6)
            | (u8::from(chunk[7][3] > threshold) << 7);
        mask |= u64::from(byte) << (k * 8);
    }
    if !tail.is_empty() {
        let mut byte = 0u8;
        for (b, px) in tail.iter().enumerate() {
            byte |= u8::from(px[3] > threshold) << b;
        }
        mask |= u64::from(byte) << (full8.len() * 8);
    }
    mask
}

/// The outline of the largest solid shape of a `side` by `side` RGBA picture, in parts of the side.
pub fn trace(rgba: &[u8], side: usize) -> Option<Vec<Point>> {
    if !(1..=MAX_SIDE).contains(&side) || rgba.len() != side * side * 4 {
        return None;
    }
    let pixels = rgba.as_chunks::<4>().0;
    let mut peak = 0u8;
    for chunk in pixels.chunks(64) {
        let mut local = 0u8;
        let (full8, tail) = chunk.as_chunks::<8>();
        for p in full8 {
            let m0 = p[0][3].max(p[1][3]);
            let m1 = p[2][3].max(p[3][3]);
            let m2 = p[4][3].max(p[5][3]);
            let m3 = p[6][3].max(p[7][3]);
            local = local.max(m0.max(m1).max(m2.max(m3)));
        }
        for p in tail {
            local = local.max(p[3]);
        }
        if local > peak {
            peak = local;
            if peak == u8::MAX {
                break;
            }
        }
    }
    if peak == 0 {
        return None;
    }
    let threshold = peak / 2;
    let words = side.div_ceil(64);
    let filled_len = (side + 2) * words;
    let mut buffer = vec![0u64; filled_len + side * words];
    let (filled, east) = buffer.split_at_mut(filled_len);
    for y in 0..side {
        let row = &pixels[y * side..][..side];
        let filled_offset = (y + 1) * words;
        let up_offset = y * words;
        let east_offset = y * words;
        for (w, block) in row.chunks(64).enumerate() {
            let mask = pack_block(block, threshold);
            filled[filled_offset + w] = mask;
            east[east_offset + w] = mask & !filled[up_offset + w];
        }
    }
    let best = largest(filled, east, words, side)?;
    if best.len() < 3 {
        return None;
    }
    let scale = side as f64;
    Some(simplify(&best).into_iter().map(|(x, y)| Point { x: f64::from(x) / scale, y: f64::from(y) / scale }).collect())
}

#[inline]
fn non_isolated_mask(filled: &[u64], words: usize, row: usize, w: usize) -> u64 {
    let down_row = (row + 1) * words;
    let down = filled[down_row + w];
    let prev_msb = if w > 0 { filled[down_row + w - 1] >> 63 } else { 0 };
    let next_lsb = if w + 1 < words { filled[down_row + w + 1] & 1 } else { 0 };
    filled[row * words + w] | filled[(row + 2) * words + w] | (down << 1) | prev_msb | (down >> 1) | (next_lsb << 63)
}

/// The corners of the outer border with the largest box; the borders of holes run the other way.
fn largest(filled: &[u64], east: &mut [u64], words: usize, side: usize) -> Option<Vec<(u16, u16)>> {
    let (mut best, mut points, mut best_area) = (Vec::new(), Vec::new(), 0usize);
    for sy in 0..side {
        let east_row = sy * words;
        for w in 0..words {
            let mut word = east[east_row + w];
            if word == 0 {
                continue;
            }
            if best_area >= 1 {
                word &= non_isolated_mask(filled, words, sy, w);
                east[east_row + w] = word;
            }
            while word != 0 {
                let bit = word.trailing_zeros() as usize;
                let sx = w * 64 + bit;
                if (east[east_row + w] >> bit) & 1 == 0 {
                    word &= word - 1;
                    continue;
                }
                points.clear();
                let (mut x, mut y, mut direction) = (sx, sy, 0u8);
                let (mut left, mut right, mut top, mut bottom) = (sx, sx, sy, sy);
                let mut signed_area = 0isize;
                loop {
                    let previous = direction;
                    match direction {
                        0 => {
                            let row_base = y * words;
                            let mut cur = x;
                            loop {
                                east[row_base + (cur >> 6)] &= !(1u64 << (cur & 63));
                                cur += 1;
                                if cur == sx && y == sy {
                                    x = cur;
                                    break;
                                }
                                let ar = is_filled(filled, words, side, cur, y + 1);
                                let al = is_filled(filled, words, side, cur, y);
                                if !ar {
                                    direction = 1;
                                    x = cur;
                                    break;
                                }
                                if al {
                                    direction = 3;
                                    x = cur;
                                    break;
                                }
                            }
                            right = right.max(x);
                        }
                        1 => {
                            let start_y = y;
                            let mut cur_y = y;
                            let has_left = x > 0;
                            let has_right = x < side;
                            let lw = x.wrapping_sub(1) >> 6;
                            let lbit = 1u64 << (x.wrapping_sub(1) & 63);
                            let rw = x >> 6;
                            let rbit = 1u64 << (x & 63);
                            if has_left && has_right && lw == rw {
                                let pair = lbit | rbit;
                                let mut row_off = (cur_y + 1) * words + rw;
                                loop {
                                    cur_y += 1;
                                    row_off += words;
                                    if cur_y == sy && x == sx {
                                        y = cur_y;
                                        break;
                                    }
                                    let bits = filled[row_off] & pair;
                                    if bits != lbit {
                                        direction = if (bits & lbit) == 0 { 2 } else { 0 };
                                        y = cur_y;
                                        break;
                                    }
                                }
                            } else {
                                loop {
                                    cur_y += 1;
                                    if cur_y == sy && x == sx {
                                        y = cur_y;
                                        break;
                                    }
                                    let row_off = (cur_y + 1) * words;
                                    let ar = has_left && (filled[row_off + lw] & lbit) != 0;
                                    let al = has_right && (filled[row_off + rw] & rbit) != 0;
                                    if !ar {
                                        direction = 2;
                                        y = cur_y;
                                        break;
                                    }
                                    if al {
                                        direction = 0;
                                        y = cur_y;
                                        break;
                                    }
                                }
                            }
                            signed_area += x as isize * (y - start_y) as isize;
                            bottom = bottom.max(y);
                        }
                        2 => {
                            let mut cur = x;
                            loop {
                                cur -= 1;
                                if cur == sx && y == sy {
                                    x = cur;
                                    break;
                                }
                                let ar = is_filled(filled, words, side, cur.wrapping_sub(1), y);
                                let al = is_filled(filled, words, side, cur.wrapping_sub(1), y + 1);
                                if !ar {
                                    direction = 3;
                                    x = cur;
                                    break;
                                }
                                if al {
                                    direction = 1;
                                    x = cur;
                                    break;
                                }
                            }
                            left = left.min(x);
                        }
                        _ => {
                            let start_y = y;
                            let mut cur_y = y;
                            let has_left = x > 0;
                            let has_right = x < side;
                            let lw = x.wrapping_sub(1) >> 6;
                            let lbit = 1u64 << (x.wrapping_sub(1) & 63);
                            let rw = x >> 6;
                            let rbit = 1u64 << (x & 63);
                            if has_left && has_right && lw == rw {
                                let pair = lbit | rbit;
                                let mut row_off = cur_y * words + rw;
                                loop {
                                    cur_y -= 1;
                                    row_off -= words;
                                    if cur_y == sy && x == sx {
                                        y = cur_y;
                                        break;
                                    }
                                    let bits = filled[row_off] & pair;
                                    if bits != rbit {
                                        direction = if (bits & rbit) == 0 { 0 } else { 2 };
                                        y = cur_y;
                                        break;
                                    }
                                }
                            } else {
                                loop {
                                    cur_y -= 1;
                                    if cur_y == sy && x == sx {
                                        y = cur_y;
                                        break;
                                    }
                                    let row_off = cur_y * words;
                                    let ar = has_right && (filled[row_off + rw] & rbit) != 0;
                                    let al = has_left && (filled[row_off + lw] & lbit) != 0;
                                    if !ar {
                                        direction = 0;
                                        y = cur_y;
                                        break;
                                    }
                                    if al {
                                        direction = 2;
                                        y = cur_y;
                                        break;
                                    }
                                }
                            }
                            signed_area -= x as isize * (start_y - y) as isize;
                            top = top.min(y);
                        }
                    }
                    let returned = x == sx && y == sy;
                    if previous != direction || returned {
                        points.push((x as u16, y as u16));
                    }
                    if returned {
                        break;
                    }
                }
                let area = (right - left) * (bottom - top);
                if signed_area > 0 && area > best_area {
                    std::mem::swap(&mut best, &mut points);
                    best_area = area;
                }
                word = east[east_row + w];
                if best_area >= 1 && word != 0 {
                    word &= non_isolated_mask(filled, words, sy, w);
                    east[east_row + w] = word;
                }
            }
        }
    }
    (best_area > 0).then_some(best)
}

/// Douglas and Peucker with a tolerance of three quarters of a pixel.
fn simplify(points: &[(u16, u16)]) -> Vec<(u16, u16)> {
    let step = points.len().div_ceil(2048);
    let mut path: Vec<(u16, u16)> = points.iter().copied().step_by(step).collect();
    path.push(points[0]);
    let mut keep = vec![false; path.len()];
    keep[0] = true;
    let mut pending = vec![(0, path.len() - 1)];
    while let Some((first, last)) = pending.pop() {
        let (a, b) = (path[first], path[last]);
        let (ax, ay) = (i64::from(a.0), i64::from(a.1));
        let (dx, dy) = (i64::from(b.0) - ax, i64::from(b.1) - ay);
        let length = dx * dx + dy * dy;
        let length_f = length as f64;
        let (dx_f, dy_f) = (dx as f64, dy as f64);
        let (mut farthest, mut distance) = (first, 0.75f64 * 0.75);
        let mut cross_limit = ((distance - distance * 1e-12 - 1e-9).max(0.0)) * length_f;
        for (at, &point) in path.iter().enumerate().take(last).skip(first + 1) {
            let (x, y) = (i64::from(point.0) - ax, i64::from(point.1) - ay);
            let candidate = if length == 0 {
                (x * x + y * y) as f64
            } else {
                let dot = x * dx + y * dy;
                if dot <= 0 {
                    (x * x + y * y) as f64
                } else if dot >= length {
                    let (ux, uy) = (x - dx, y - dy);
                    (ux * ux + uy * uy) as f64
                } else {
                    let cross = x * dy - y * dx;
                    if (cross * cross) as f64 <= cross_limit {
                        continue;
                    }
                    let along = dot as f64 / length_f;
                    let (u, v) = (x as f64 - along * dx_f, y as f64 - along * dy_f);
                    u * u + v * v
                }
            };
            if candidate > distance {
                (farthest, distance) = (at, candidate);
                cross_limit = ((distance - distance * 1e-12 - 1e-9).max(0.0)) * length_f;
            }
        }
        if farthest != first {
            keep[farthest] = true;
            pending.push((first, farthest));
            pending.push((farthest, last));
        }
    }
    let result: Vec<(u16, u16)> = path.iter().zip(keep).filter(|pair| pair.1).map(|pair| *pair.0).collect();
    if result.len() >= 3 { result } else { points.to_vec() }
}
