use crate::math::{Vec3, cross, direction, dot, length};
use crate::parallel::{parts, share};
use crate::source::Corner;
use crate::table::Table;
use std::ops::Range;

const THRESHOLD: f32 = 0.6;
const MAX_FACES_PER_VERTEX: usize = 64;
const NO_GROUP: u8 = u8::MAX;
const WORK_PER_PART: usize = 1 << 16;

fn point(positions: &[f32], index: usize) -> Vec3 {
    [positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2]]
}

fn vertex_normal(window: &[i32], faces: &[Vec3], face: Vec3) -> Vec3 {
    let mut sum = [0.0f32; 3];
    for place in window {
        let other = faces[*place as usize];
        if dot(other, face) >= THRESHOLD {
            sum = [sum[0] + other[0], sum[1] + other[1], sum[2] + other[2]];
        }
    }
    direction(sum)
}

fn face_normal(positions: &[f32], triangle: &[Corner; 3]) -> Vec3 {
    let vertex_count = positions.len() / 3;
    let (a, b, c) = (triangle[0].position as usize, triangle[1].position as usize, triangle[2].position as usize);
    if a >= vertex_count || b >= vertex_count || c >= vertex_count {
        return [0.0; 3];
    }
    let (pa, pb, pc) = (point(positions, a), point(positions, b), point(positions, c));
    let normal = cross([pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]], [pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]]);
    let size = length(normal);
    if size > 0.0 && size.is_finite() { [normal[0] / size, normal[1] / size, normal[2] / size] } else { [0.0; 3] }
}

struct Adjacency {
    starts: Vec<i32>,
    faces_of: Vec<i32>,
}

impl Adjacency {
    fn window(&self, vertex: usize) -> (usize, usize) {
        let start = self.starts[vertex] as usize;
        (start, (self.starts[vertex + 1] as usize).min(start + MAX_FACES_PER_VERTEX))
    }

    fn group(&self, faces: &[Vec3], vertices: Range<usize>, groups: &mut [u8]) {
        let base = self.starts[vertices.start] as usize;
        let mut seen: Vec<Vec3> = Vec::new();
        for vertex in vertices {
            let (start, end) = self.window(vertex);
            let window = &self.faces_of[start..end];
            if window.iter().enumerate().all(|(i, &place)| {
                let face = faces[place as usize];
                window[..=i].iter().all(|&other| dot(face, faces[other as usize]) >= THRESHOLD)
            }) {
                groups[start - base..end - base].fill(0);
                continue;
            }
            seen.clear();
            for (offset, place) in window.iter().enumerate() {
                let normal = vertex_normal(window, faces, faces[*place as usize]);
                let group = seen.iter().position(|known| *known == normal).unwrap_or_else(|| {
                    seen.push(normal);
                    seen.len() - 1
                });
                groups[start - base + offset] = group as u8;
            }
        }
    }
}

pub fn generate(positions: &[f32], corners: &mut [Corner], threads: usize) -> Vec<f32> {
    let vertex_count = positions.len() / 3;
    let face_count = corners.len() / 3;
    let triangles = corners.as_chunks::<3>().0;
    let mut faces = vec![[0.0f32; 3]; face_count];
    let face_parts = parts(threads, face_count, WORK_PER_PART);
    let size = face_count.div_ceil(face_parts).max(1);
    let fill = |slots: &mut [Vec3], triangles: &[[Corner; 3]]| {
        for (slot, triangle) in slots.iter_mut().zip(triangles) {
            *slot = face_normal(positions, triangle);
        }
    };
    if face_parts > 1 {
        std::thread::scope(|scope| {
            let fill = &fill;
            for (slots, triangles) in faces.chunks_mut(size).zip(triangles.chunks(size)) {
                share(scope, move || fill(slots, triangles));
            }
        });
    } else {
        fill(&mut faces, triangles);
    }
    let usable = |triangle: &[Corner]| triangle.iter().all(|corner| (corner.position as usize) < vertex_count);
    let mut starts = vec![0i32; vertex_count + 1];
    for triangle in triangles.iter().filter(|triangle| usable(*triangle)) {
        for corner in triangle {
            starts[corner.position as usize + 1] += 1;
        }
    }
    for vertex in 0..vertex_count {
        starts[vertex + 1] += starts[vertex];
    }
    let mut filled = starts.clone();
    let mut faces_of = vec![0i32; starts[vertex_count] as usize];
    for (face, triangle) in triangles.iter().enumerate().filter(|(_, triangle)| usable(*triangle)) {
        for corner in triangle {
            let vertex = corner.position as usize;
            faces_of[filled[vertex] as usize] = face as i32;
            filled[vertex] += 1;
        }
    }
    let adjacency = Adjacency { starts, faces_of };
    let mut groups = vec![NO_GROUP; adjacency.faces_of.len()];
    let vertex_parts = parts(threads, adjacency.faces_of.len(), WORK_PER_PART / 4);
    if vertex_parts > 1 && vertex_count > 0 {
        let per = vertex_count.div_ceil(vertex_parts).max(1);
        std::thread::scope(|scope| {
            let mut rest: &mut [u8] = &mut groups;
            let (adjacency, faces) = (&adjacency, &faces);
            for first in (0..vertex_count).step_by(per) {
                let last = (first + per).min(vertex_count);
                let slots = (adjacency.starts[last] - adjacency.starts[first]) as usize;
                let (mine, remaining) = std::mem::take(&mut rest).split_at_mut(slots);
                rest = remaining;
                share(scope, move || adjacency.group(faces, first..last, mine));
            }
        });
    } else if vertex_count > 0 {
        adjacency.group(&faces, 0..vertex_count, &mut groups);
    }

    filled.copy_from_slice(&adjacency.starts);
    let mut known = vec![u32::MAX; adjacency.faces_of.len()];
    let mut normals: Vec<Vec3> = Vec::new();
    let mut table = Table::new();
    for index in 0..corners.len() {
        let vertex = corners[index].position as usize;
        if index / 3 >= face_count || vertex >= vertex_count {
            continue;
        }
        let (start, end) = adjacency.window(vertex);
        let mut slot = None;
        if usable(&corners[index / 3 * 3..index / 3 * 3 + 3]) {
            let place = filled[vertex] as usize;
            filled[vertex] += 1;
            if place < end && groups[place] != NO_GROUP {
                slot = Some(start + usize::from(groups[place]));
            }
        }
        if let Some(id) = slot.map(|slot| known[slot]).filter(|id| *id != u32::MAX) {
            corners[index].normal = id;
            continue;
        }
        let normal = vertex_normal(&adjacency.faces_of[start..end], &faces, faces[index / 3]);
        let [x, y, z] = normal.map(|value| u64::from((value + 0.0).to_bits()));
        let id = table.index([x << 32 | y, z, 0], normals.len(), |index| normals[index] == normal);
        if id as usize == normals.len() {
            normals.push(normal);
        }
        if let Some(slot) = slot {
            known[slot] = id;
        }
        corners[index].normal = id;
    }
    normals.into_flattened()
}
