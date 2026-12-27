#![forbid(unsafe_code)]

const MAX_SIDE: usize = 256;
const EAST: u8 = 1;
const SOUTH: u8 = 2;
const WEST: u8 = 4;
const NORTH: u8 = 8;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

/// The outline of the largest solid shape of a `side` by `side` RGBA picture, in parts of the side.
pub fn trace(rgba: &[u8], side: usize) -> Option<Vec<Point>> {
    if !(1..=MAX_SIDE).contains(&side) || rgba.len() != side * side * 4 {
        return None;
    }
    let pixels = rgba.as_chunks::<4>().0;
    let peak = pixels.iter().map(|pixel| pixel[3]).max().filter(|&peak| peak > 0)?;
    let pitch = side + 1;
    let mut edges = vec![0u8; pitch * pitch];
    let mut above = &mut [false; MAX_SIDE + 2];
    let mut below = &mut [false; MAX_SIDE + 2];
    for (y, row) in edges.chunks_exact_mut(pitch).enumerate() {
        if y < side {
            for (filled, pixel) in below[1..pitch].iter_mut().zip(&pixels[y * side..][..side]) {
                *filled = pixel[3] > peak / 2;
            }
        } else {
            below[1..pitch].fill(false);
        }
        for (x, edge) in row.iter_mut().enumerate() {
            let (nw, ne) = (above[x], above[x + 1]);
            let (sw, se) = (below[x], below[x + 1]);
            *edge = (u8::from(se & !ne) * EAST)
                | (u8::from(sw & !se) * SOUTH)
                | (u8::from(nw & !sw) * WEST)
                | (u8::from(ne & !nw) * NORTH);
        }
        std::mem::swap(&mut above, &mut below);
    }
    let best = largest(&mut edges, pitch)?;
    if best.len() < 3 {
        return None;
    }
    let scale = side as f64;
    Some(simplify(&best).into_iter().map(|point| Point { x: point.x / scale, y: point.y / scale }).collect())
}

/// The corners of the outer border with the largest box; the borders of holes run the other way.
fn largest(edges: &mut [u8], pitch: usize) -> Option<Vec<Point>> {
    let steps = [1, pitch as isize, -1, -(pitch as isize)];
    let (mut best, mut points, mut best_area) = (Vec::new(), Vec::new(), 0);
    const BLOCK: usize = 32;
    let mut cursor = 0;
    while cursor < edges.len() {
        if edges[cursor] == 0 && edges[cursor..].starts_with(&[0; BLOCK]) {
            cursor += BLOCK;
            continue;
        }
        let start = cursor;
        cursor += 1;
        if edges[start] & EAST == 0 {
            continue;
        }
        points.clear();
        let (mut at, mut direction) = (start, 0);
        let (mut left, mut right, mut top, mut bottom) = (pitch, 0, pitch, 0);
        let mut signed_area = 0isize;
        loop {
            let (x, y) = (at % pitch, at / pitch);
            (left, right) = (left.min(x), right.max(x));
            (top, bottom) = (top.min(y), bottom.max(y));
            let next = at.wrapping_add_signed(steps[direction]);
            signed_area += x as isize * ((next / pitch) as isize - y as isize);
            edges[at] &= !(1 << direction);
            let previous = direction;
            at = next;
            if at != start {
                let turned = (previous + 1) % 4;
                if edges[at] & (1 << turned) != 0 {
                    direction = turned;
                } else if edges[at] & (1 << previous) == 0 {
                    direction = (previous + 3) % 4;
                }
            }
            if previous != direction || at == start {
                points.push(Point { x: (at % pitch) as f64, y: (at / pitch) as f64 });
            }
            if at == start {
                break;
            }
        }
        let area = (right - left) * (bottom - top);
        if signed_area > 0 && area > best_area {
            std::mem::swap(&mut best, &mut points);
            best_area = area;
        }
    }
    (best_area > 0).then_some(best)
}

/// Douglas and Peucker with a tolerance of three quarters of a pixel.
fn simplify(points: &[Point]) -> Vec<Point> {
    let step = points.len().div_ceil(2048);
    let mut path: Vec<Point> = points.iter().copied().step_by(step).collect();
    path.push(points[0]);
    let mut keep = vec![false; path.len()];
    keep[0] = true;
    let mut pending = vec![(0, path.len() - 1)];
    while let Some((first, last)) = pending.pop() {
        let (a, b) = (path[first], path[last]);
        let (dx, dy) = (b.x - a.x, b.y - a.y);
        let length = dx * dx + dy * dy;
        let (mut farthest, mut distance) = (first, 0.75 * 0.75);
        for (at, point) in path.iter().enumerate().take(last).skip(first + 1) {
            let (x, y) = (point.x - a.x, point.y - a.y);
            let along = if length == 0.0 { 0.0 } else { ((x * dx + y * dy) / length).clamp(0.0, 1.0) };
            let (u, v) = (x - along * dx, y - along * dy);
            if u * u + v * v > distance {
                (farthest, distance) = (at, u * u + v * v);
            }
        }
        if farthest != first {
            keep[farthest] = true;
            pending.push((first, farthest));
            pending.push((farthest, last));
        }
    }
    let result: Vec<Point> = path.iter().zip(keep).filter(|pair| pair.1).map(|pair| *pair.0).collect();
    if result.len() >= 3 { result } else { points.to_vec() }
}
