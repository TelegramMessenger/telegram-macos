use crate::math::{Vec3, cross, direction, dot, length};
use crate::source::Corner;
use crate::table::Table;

const THRESHOLD: f32 = 0.6;
const MAX_FACES_PER_VERTEX: usize = 64;

fn point(positions: &[f32], index: usize) -> Vec3 {
    [positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2]]
}

pub fn generate(positions: &[f32], corners: &mut [Corner]) -> Vec<f32> {
    let vertex_count = positions.len() / 3;
    let face_count = corners.len() / 3;
    let mut faces = vec![[0.0f32; 3]; face_count];
    let mut counts = vec![0i32; vertex_count + 1];
    for (face, triangle) in corners.as_chunks::<3>().0.iter().enumerate() {
        let (a, b, c) = (triangle[0].position as usize, triangle[1].position as usize, triangle[2].position as usize);
        if a >= vertex_count || b >= vertex_count || c >= vertex_count {
            continue;
        }
        let (pa, pb, pc) = (point(positions, a), point(positions, b), point(positions, c));
        let normal =
            cross([pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]], [pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]]);
        let size = length(normal);
        faces[face] = if size > 0.0 && size.is_finite() {
            [normal[0] / size, normal[1] / size, normal[2] / size]
        } else {
            [0.0; 3]
        };
        counts[a] += 1;
        counts[b] += 1;
        counts[c] += 1;
    }
    let mut starts = vec![0i32; vertex_count + 1];
    for vertex in 0..vertex_count {
        starts[vertex + 1] = starts[vertex] + counts[vertex];
    }
    let mut filled = starts.clone();
    let mut adjacent = vec![0i32; starts[vertex_count] as usize];
    for (index, corner) in corners[..face_count * 3].iter().enumerate() {
        let base = index / 3 * 3;
        let (a, b, c) =
            (corners[base].position as usize, corners[base + 1].position as usize, corners[base + 2].position as usize);
        if a >= vertex_count || b >= vertex_count || c >= vertex_count {
            continue;
        }
        let vertex = corner.position as usize;
        adjacent[filled[vertex] as usize] = (index / 3) as i32;
        filled[vertex] += 1;
    }
    let mut normals = Vec::new();
    let mut table = Table::new();
    let mut found: Vec<Vec3> = Vec::new();
    for index in 0..corners.len() {
        let vertex = corners[index].position as usize;
        if index / 3 >= face_count || vertex >= vertex_count {
            continue;
        }
        let face = faces[index / 3];
        let mut sum = [0.0f32; 3];
        let start = starts[vertex] as usize;
        let end = (starts[vertex + 1] as usize).min(start + MAX_FACES_PER_VERTEX);
        for place in start..end {
            let other = faces[adjacent[place] as usize];
            if dot(other, face) >= THRESHOLD {
                sum = [sum[0] + other[0], sum[1] + other[1], sum[2] + other[2]];
            }
        }
        let normal = direction(sum);
        let [x, y, z] = normal.map(|value| u64::from((value + 0.0).to_bits()));
        let existing = table.index([x << 32 | y, z, 0], found.len(), |index| found[index] == normal);
        if existing as usize == found.len() {
            found.push(normal);
            normals.extend_from_slice(&normal);
        }
        corners[index].normal = existing;
    }
    normals
}
