use super::stage::Stage;
use super::transform::PI;
use crate::math::{cosine, sine};

const SEGMENTS: usize = 10;

#[derive(Default)]
pub struct Gprim {
    pub points: Vec<[f32; 3]>,
    pub normals: Vec<[f32; 3]>,
    pub triangles: Vec<usize>,
    pub double_sided: bool,
}

struct Ring {
    height: f32,
    radius: f32,
    along: f32,
    out: f32,
}

fn ring(height: f32, radius: f32, along: f32, out: f32) -> Ring {
    Ring { height, radius, along, out }
}

pub fn shape(stage: &Stage, node: u32) -> Option<Gprim> {
    let number = |name: &str, fallback: f32| {
        let value =
            stage.value_named(node, name).and_then(|value| value.double()).map_or(fallback, |value| value as f32);
        if value.is_finite() { value.abs() } else { fallback }
    };
    let axis_name = stage.value_named(node, "axis").and_then(|value| value.text()).map(|text| stage.text(text));
    let axis = match axis_name {
        Some("X") => 0,
        Some("Y") => 1,
        _ => 2,
    };
    let mut shape = Gprim::default();
    match stage.text(stage.nodes[node as usize].type_name) {
        "Cube" => shape.cube(number("size", 2.0) / 2.0),
        "Sphere" => {
            let radius = number("radius", 1.0);
            let profile: Vec<Ring> = (1..10)
                .map(|step| {
                    let angle = step as f32 * PI / 10.0;
                    ring(-radius * cosine(angle), radius * sine(angle), -cosine(angle), sine(angle))
                })
                .collect();
            shape.lathe(2, &profile, (Some(-radius), Some(radius)));
        }
        "Cylinder" => {
            let radius = number("radius", 1.0);
            let half = number("height", 2.0) / 2.0;
            shape.lathe(axis, &[ring(-half, 0.0, -1.0, 0.0), ring(-half, radius, -1.0, 0.0)], (Some(-half), None));
            shape.lathe(axis, &[ring(-half, radius, 0.0, 1.0), ring(half, radius, 0.0, 1.0)], (None, None));
            shape.lathe(axis, &[ring(half, radius, 1.0, 0.0), ring(half, 0.0, 1.0, 0.0)], (None, Some(half)));
        }
        "Cone" => {
            let radius = number("radius", 1.0);
            let half = number("height", 2.0) / 2.0;
            shape.lathe(axis, &[ring(-half, radius, 0.0, 0.0)], (Some(-half), Some(half)));
            shape.normals.clear();
        }
        "Capsule" => {
            let radius = number("radius", 0.5);
            let half = number("height", 1.0) / 2.0;
            let lower: Vec<Ring> = (1..=4)
                .map(|step| {
                    let angle = -PI / 2.0 + step as f32 * PI / 8.0;
                    ring(-half + radius * sine(angle), radius * cosine(angle), sine(angle), cosine(angle))
                })
                .collect();
            let upper: Vec<Ring> =
                lower.iter().rev().map(|entry| ring(-entry.height, entry.radius, -entry.along, entry.out)).collect();
            let profile: Vec<Ring> = lower.into_iter().chain(upper).collect();
            shape.lathe(axis, &profile, (Some(-half - radius), Some(half + radius)));
        }
        "Plane" => {
            shape.plane(axis, number("width", 2.0) / 2.0, number("length", 2.0) / 2.0);
        }
        _ => return None,
    }
    Some(shape)
}

fn placed(axis: usize, height: f32, x: f32, y: f32) -> [f32; 3] {
    match axis {
        0 => [height, x, y],
        1 => [y, height, x],
        _ => [x, y, height],
    }
}

impl Gprim {
    fn cube(&mut self, half: f32) {
        let signs: [[f32; 3]; 8] = [
            [1.0, 1.0, 1.0],
            [-1.0, 1.0, 1.0],
            [-1.0, -1.0, 1.0],
            [1.0, -1.0, 1.0],
            [-1.0, -1.0, -1.0],
            [-1.0, 1.0, -1.0],
            [1.0, 1.0, -1.0],
            [1.0, -1.0, -1.0],
        ];
        self.points = signs.iter().map(|sign| [sign[0] * half, sign[1] * half, sign[2] * half]).collect();
        for face in [[0, 1, 2, 3], [4, 5, 6, 7], [0, 6, 5, 1], [4, 7, 3, 2], [0, 3, 7, 6], [4, 2, 1, 5]] {
            self.triangles.extend([face[0], face[1], face[2], face[0], face[2], face[3]]);
        }
    }

    fn plane(&mut self, axis: usize, width: f32, length: f32) {
        let (x, y) = if axis == 2 { (width, length) } else { (length, width) };
        let corners = [(-x, -y), (x, -y), (x, y), (-x, y)];
        self.points = corners.iter().map(|&(x, y)| placed(axis, 0.0, x, y)).collect();
        self.normals = vec![placed(axis, 1.0, 0.0, 0.0); 4];
        self.triangles = vec![0, 1, 2, 0, 2, 3];
        self.double_sided = true;
    }

    fn lathe(&mut self, axis: usize, profile: &[Ring], poles: (Option<f32>, Option<f32>)) {
        let first = self.points.len();
        for entry in profile {
            for segment in 0..SEGMENTS {
                let angle = segment as f32 * 2.0 * PI / SEGMENTS as f32;
                self.points.push(placed(axis, entry.height, entry.radius * cosine(angle), entry.radius * sine(angle)));
                self.normals.push(placed(axis, entry.along, entry.out * cosine(angle), entry.out * sine(angle)));
            }
        }
        for index in 0..profile.len().saturating_sub(1) {
            for segment in 0..SEGMENTS {
                let a = first + index * SEGMENTS + segment;
                let b = first + index * SEGMENTS + (segment + 1) % SEGMENTS;
                if profile[index].radius > 0.0 {
                    self.triangles.extend([a, b, b + SEGMENTS]);
                }
                if profile[index + 1].radius > 0.0 {
                    self.triangles.extend([a, b + SEGMENTS, a + SEGMENTS]);
                }
            }
        }
        let mut cap = |height: Option<f32>, index: usize, sign: f32| {
            let Some(height) = height else { return };
            if profile[index].radius <= 0.0 {
                return;
            }
            let pole = self.points.len();
            let base = first + index * SEGMENTS;
            self.points.push(placed(axis, height, 0.0, 0.0));
            self.normals.push(placed(axis, sign, 0.0, 0.0));
            for segment in 0..SEGMENTS {
                let next = (segment + 1) % SEGMENTS;
                if sign < 0.0 {
                    self.triangles.extend([pole, base + next, base + segment]);
                } else {
                    self.triangles.extend([pole, base + segment, base + next]);
                }
            }
        };
        cap(poles.0, 0, -1.0);
        cap(poles.1, profile.len() - 1, 1.0);
    }
}
