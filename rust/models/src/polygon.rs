use crate::math::{Vec3, cross, dot};

const MAX_EAR_CORNERS: usize = 128;
const EAR_MARGIN: f32 = 1e-4;

fn sub(a: Vec3, b: Vec3) -> Vec3 {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

#[inline(always)]
pub fn triangles(points: &[Vec3], mut body: impl FnMut(usize, usize, usize)) {
    if points.len() > 3
        && let Some(ears) = ears(points)
    {
        for (a, b, c) in ears {
            body(a, b, c);
        }
    } else {
        for index in 1..points.len().saturating_sub(1).max(1) {
            body(0, index, index + 1);
        }
    }
}

fn normal(points: &[Vec3]) -> Vec3 {
    let count = points.len();
    let mut normal = [0.0f32; 3];
    for index in 0..count {
        let a = points[index];
        let b = points[if index + 1 == count { 0 } else { index + 1 }];
        normal[0] += (a[1] - b[1]) * (a[2] + b[2]);
        normal[1] += (a[2] - b[2]) * (a[0] + b[0]);
        normal[2] += (a[0] - b[0]) * (a[1] + b[1]);
    }
    normal
}

pub fn is_flat_with_a_notch(points: &[Vec3]) -> bool {
    let normal = normal(points);
    let size = dot(normal, normal);
    let from_first = |point: &Vec3| sub(*point, points[0]);
    let is_flat = |point: &Vec3| dot(from_first(point), normal).powi(2) <= 1e-6 * size * size.sqrt();
    let turns_back = |pair: &[Vec3]| dot(cross(from_first(&pair[0]), from_first(&pair[1])), normal) < -1e-6 * size;
    points.windows(2).any(turns_back) && points.iter().all(is_flat)
}

fn ears(points: &[Vec3]) -> Option<Vec<(usize, usize, usize)>> {
    let count = points.len();
    if count > MAX_EAR_CORNERS {
        return None;
    }
    let normal = normal(points);
    if count == 4
        && dot(cross(sub(points[1], points[0]), sub(points[2], points[0])), normal) > 0.0
        && dot(cross(sub(points[2], points[0]), sub(points[3], points[0])), normal) > 0.0
    {
        return None;
    }
    let margin = dot(normal, normal).sqrt() * EAR_MARGIN;
    let mut remaining: Vec<usize> = (0..count).collect();
    let mut start = 0;
    let mut result = Vec::with_capacity(count - 2);
    while remaining.len() > 3 {
        let mut clipped = false;
        for step in 0..remaining.len() * 2 {
            let length = remaining.len();
            let margin = if step < length { margin } else { 0.0 };
            let index = (start + step) % length;
            let previous = remaining[(index + length - 1) % length];
            let current = remaining[index];
            let next = remaining[(index + 1) % length];
            let (a, b, c) = (points[previous], points[current], points[next]);
            let convex = dot(cross(sub(b, a), sub(c, a)), normal) > 0.0;
            if !convex {
                continue;
            }
            let blocked = remaining.iter().any(|&other| {
                let p = points[other];
                if p == a || p == b || p == c {
                    return false;
                }
                let inside = |from: Vec3, to: Vec3| {
                    let edge = sub(to, from);
                    dot(cross(edge, sub(p, from)), normal) > -margin * dot(edge, edge)
                };
                inside(a, b) && inside(b, c) && inside(c, a)
            });
            if !blocked {
                result.push((previous, current, next));
                remaining.remove(index);
                start = (index + remaining.len() - 1) % remaining.len();
                clipped = true;
                break;
            }
        }
        if !clipped {
            return None;
        }
    }
    result.push((remaining[0], remaining[1], remaining[2]));
    Some(result)
}
