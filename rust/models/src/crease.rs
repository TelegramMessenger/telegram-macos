use crate::math::{Vec3, cross, direction, dot, length};
use crate::source::Corner;

const THRESHOLD: f32 = 0.6;
const MAX_FACES_PER_VERTEX: usize = 64;

fn point(positions: &[f32], index: usize) -> Vec3 {
    [positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2]]
}

struct Table {
    slots: Vec<u32>,
}

impl Table {
    fn hash(normal: Vec3) -> u64 {
        let mut state = 0x9e37_79b9_7f4a_7c15u64;
        for value in normal {
            state = (state ^ u64::from((value + 0.0).to_bits())).wrapping_mul(0xff51_afd7_ed55_8ccd);
            state ^= state >> 32;
        }
        state
    }

    fn index(&mut self, normal: Vec3, found: &mut Vec<Vec3>) -> u32 {
        if found.len() * 2 >= self.slots.len() {
            let size = self.slots.len() * 2;
            self.slots = vec![u32::MAX; size];
            for (index, value) in found.iter().enumerate() {
                let mut place = Self::hash(*value) as usize & (size - 1);
                while self.slots[place] != u32::MAX {
                    place = (place + 1) & (size - 1);
                }
                self.slots[place] = index as u32;
            }
        }
        let mask = self.slots.len() - 1;
        let mut place = Self::hash(normal) as usize & mask;
        loop {
            let slot = self.slots[place];
            if slot == u32::MAX {
                self.slots[place] = found.len() as u32;
                found.push(normal);
                return found.len() as u32 - 1;
            }
            if found[slot as usize] == normal {
                return slot;
            }
            place = (place + 1) & mask;
        }
    }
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
    let mut table = Table { slots: vec![u32::MAX; 64] };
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
        let next = found.len() as u32;
        let existing = table.index(normal, &mut found);
        if existing == next {
            normals.extend_from_slice(&normal);
        }
        corners[index].normal = existing;
    }
    normals
}
