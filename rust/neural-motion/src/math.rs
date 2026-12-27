use std::ops::Range;

#[inline(always)]
pub fn swift_min_f32(a: f32, b: f32) -> f32 {
    if b < a { b } else { a }
}

#[inline(always)]
pub fn swift_max_f32(a: f32, b: f32) -> f32 {
    if b >= a { b } else { a }
}

#[inline(always)]
pub fn swift_min_f64(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

#[inline(always)]
pub fn swift_max_f64(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

#[inline(always)]
pub fn smoothstep(edge0: f32, edge1: f32, x: f32) -> f32 {
    let t = swift_min_f32(1.0, swift_max_f32(0.0, (x - edge0) / (edge1 - edge0)));
    t * t * (3.0 - 2.0 * t)
}

#[inline(always)]
pub fn quantize_clamped(value: f32) -> u8 {
    let u = swift_min_f32(255.0, swift_max_f32(0.0, value * 255.0 + 0.5));
    let z = u + 8_388_608.0;
    let r = z - 8_388_608.0;
    z.to_bits().wrapping_sub(u32::from(r > u)) as u8
}

#[inline(always)]
pub fn quantize_unit(value: f32) -> u8 {
    let u = value * 255.0 + 0.5;
    let z = u + 8_388_608.0;
    let r = z - 8_388_608.0;
    z.to_bits().wrapping_sub(u32::from(r > u)) as u8
}

#[inline(always)]
pub fn dot2(a: [f32; 2], b: [f32; 2]) -> f32 {
    a[0] * b[0] + a[1] * b[1]
}

#[inline(always)]
pub fn dot3(a: [f32; 3], b: [f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

#[inline(always)]
pub fn len2(a: [f32; 2]) -> f32 {
    dot2(a, a).sqrt()
}

#[inline(always)]
pub fn len3(a: [f32; 3]) -> f32 {
    dot3(a, a).sqrt()
}

#[inline(always)]
pub fn sub2(a: [f32; 2], b: [f32; 2]) -> [f32; 2] {
    [a[0] - b[0], a[1] - b[1]]
}

#[inline(always)]
pub fn add2(a: [f32; 2], b: [f32; 2]) -> [f32; 2] {
    [a[0] + b[0], a[1] + b[1]]
}

#[inline(always)]
pub fn scale2(a: [f32; 2], s: f32) -> [f32; 2] {
    [a[0] * s, a[1] * s]
}

#[inline(always)]
pub fn div2(a: [f32; 2], s: f32) -> [f32; 2] {
    [a[0] / s, a[1] / s]
}

#[inline(always)]
pub fn sub3(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

#[inline(always)]
pub fn add3(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
}

#[inline(always)]
pub fn scale3(a: [f32; 3], s: f32) -> [f32; 3] {
    [a[0] * s, a[1] * s, a[2] * s]
}

#[inline(always)]
pub fn div3(a: [f32; 3], s: f32) -> [f32; 3] {
    [a[0] / s, a[1] / s, a[2] / s]
}

#[inline(always)]
pub fn dist2(a: [f32; 2], b: [f32; 2]) -> f32 {
    len2(sub2(a, b))
}

#[inline(always)]
pub fn dist3(a: [f32; 3], b: [f32; 3]) -> f32 {
    len3(sub3(a, b))
}

#[inline(always)]
pub fn norm3(a: [f32; 3]) -> [f32; 3] {
    div3(a, len3(a))
}

#[inline(always)]
pub fn cross3(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
}

#[inline(always)]
pub fn floor_i64(value: f32) -> i64 {
    let whole = value as i64;
    whole.saturating_sub(i64::from(whole as f32 > value))
}

#[inline(always)]
pub fn ceil_i64(value: f32) -> i64 {
    let whole = value as i64;
    whole.saturating_add(i64::from((whole as f32) < value))
}

#[inline(always)]
pub fn canvas_dim(extent: f64, scale: f64) -> Option<usize> {
    let product = extent * scale;
    let clamped = swift_max_f64(1.0, product);
    if !clamped.is_finite() || clamped > (i32::MAX as f64) {
        return None;
    }
    Some((clamped as isize).max(1) as usize)
}

#[inline(always)]
pub fn covered_square(d2: f32, low: f32, high: f32, low_sq: f32, high_sq: f32) -> f32 {
    if d2 >= high_sq {
        return 0.0;
    }
    if d2 <= low_sq {
        return 1.0;
    }
    1.0 - smoothstep(low, high, d2.sqrt())
}

#[inline(always)]
pub fn segment_row_range(
    py: f32,
    ax: f32,
    ay: f32,
    length: f32,
    radius: f32,
    limit: f32,
    origin_x: f32,
    scale: f32,
    min_x: usize,
    max_x: usize,
) -> Range<usize> {
    if !(length >= 1e-2) {
        return min_x..max_x;
    }
    let mut lo = f32::INFINITY;
    let mut hi = f32::NEG_INFINITY;
    let py2 = py * py;
    if py2 <= limit {
        let s = (limit - py2).sqrt();
        lo = -s;
        hi = s;
    }
    let dy1 = py - ay;
    let dy12 = dy1 * dy1;
    if dy12 <= limit {
        let s = (limit - dy12).sqrt();
        lo = swift_min_f32(lo, ax - s);
        hi = swift_max_f32(hi, ax + s);
    }
    let box_min_x = swift_min_f32(0.0, ax) - radius;
    let box_max_x = swift_max_f32(0.0, ax) + radius;
    let span_y = ax.abs() * (radius / length);
    if py >= swift_min_f32(0.0, ay) - span_y && py <= swift_max_f32(0.0, ay) + span_y {
        if ay.abs() > 1e-4 * length {
            let mid = py * ax / ay;
            let half = radius * length / ay.abs();
            let s_lo = swift_max_f32(box_min_x, mid - half);
            let s_hi = swift_min_f32(box_max_x, mid + half);
            if s_lo <= s_hi {
                lo = swift_min_f32(lo, s_lo);
                hi = swift_max_f32(hi, s_hi);
            }
        } else if py >= swift_min_f32(0.0, ay) - radius && py <= swift_max_f32(0.0, ay) + radius {
            lo = swift_min_f32(lo, box_min_x);
            hi = swift_max_f32(hi, box_max_x);
        }
    }
    if !(lo <= hi) {
        return min_x..min_x;
    }
    let low_f = (origin_x + lo) * scale;
    let high_f = (origin_x + hi) * scale;
    if !low_f.is_finite() || !high_f.is_finite() {
        return min_x..max_x;
    }
    let ix0 = (min_x as i64).max(floor_i64(low_f).saturating_sub(1));
    let ix1 = (max_x as i64).min(ceil_i64(high_f).saturating_add(1));
    let start = ix0.clamp(0, max_x as i64) as usize;
    let end = ix1.clamp(start as i64, max_x as i64) as usize;
    start..end
}
