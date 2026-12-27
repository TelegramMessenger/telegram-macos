use crate::math::{Vec3, cross, direction, dot, length};
use crate::parallel::{parts, share};
use crate::source::Corner;
use crate::table::Table;

const THRESHOLD: f32 = 0.6;
const MAX_FACES_PER_VERTEX: usize = 64;
const KNOWN: usize = 8;
const WORK_PER_PART: usize = 1 << 16;

fn point(positions: &[f32], index: usize) -> Vec3 {
    [positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2]]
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

pub fn generate(positions: &[f32], corners: &mut [Corner], in_order: bool, threads: usize) -> Vec<f32> {
    let vertex_count = positions.len() / 3;
    let face_count = corners.len() / 3;
    let mut faces = vec![[0.0f32; 3]; face_count];
    let triangles = corners.as_chunks::<3>().0;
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
    let mut starts = vec![0u32; vertex_count + 1];
    for triangle in triangles {
        if triangle.iter().all(|corner| (corner.position as usize) < vertex_count) {
            for corner in triangle {
                starts[corner.position as usize + 1] += 1;
            }
        }
    }
    for vertex in 0..vertex_count {
        starts[vertex + 1] += starts[vertex];
    }
    let mut filled = starts.clone();
    let mut around = vec![0u32; starts[vertex_count] as usize];
    let mut has_stray = false;
    for (face, triangle) in corners.as_chunks::<3>().0.iter().enumerate() {
        let vertices = triangle.map(|corner| corner.position as usize);
        if vertices.iter().any(|vertex| *vertex >= vertex_count) {
            has_stray = true;
            continue;
        }
        for (step, vertex) in vertices.into_iter().enumerate() {
            around[filled[vertex] as usize] = (face * 3 + step) as u32;
            filled[vertex] += 1;
        }
    }
    let mut normals = Normals {
        values: vec![0.0; vertex_count * 3],
        has_negative_zero: false,
        table: Table::new(),
        crowded: Vec::new(),
    };
    let mut near = Near([[0.0; MAX_FACES_PER_VERTEX]; 3]);
    let mut known = Vec::with_capacity(KNOWN);
    for vertex in 0..vertex_count {
        let around = &around[starts[vertex] as usize..starts[vertex + 1] as usize];
        let count = around.len().min(MAX_FACES_PER_VERTEX);
        for (place, corner) in around[..count].iter().enumerate() {
            near.set(place, faces[*corner as usize / 3]);
        }
        if count == around.len() && count > 0 && near.are_all_close(count) {
            normals.add(vertex, &[], direction(near.sum(u64::MAX, count)));
            for corner in around {
                corners[*corner as usize].normal = vertex as u32;
            }
            continue;
        }
        known.clear();
        for corner in around {
            let close = near.close(faces[*corner as usize / 3], count);
            let same = known.iter().find(|(other, _)| *other == close).map(|(_, index)| *index);
            let index = same.unwrap_or_else(|| normals.add(vertex, &known, direction(near.sum(close, count))));
            if same.is_none() && known.len() < KNOWN {
                known.push((close, index));
            }
            corners[*corner as usize].normal = index as u32;
        }
    }
    let Normals { mut values, has_negative_zero, .. } = normals;
    if has_stray {
        let index = (values.len() / 3) as u32;
        values.extend_from_slice(&direction([0.0; 3]));
        for triangle in corners.as_chunks_mut::<3>().0 {
            if triangle.iter().any(|corner| corner.position as usize >= vertex_count) {
                for corner in triangle.iter_mut().filter(|corner| (corner.position as usize) < vertex_count) {
                    corner.normal = index;
                }
            }
        }
    }
    if in_order || has_stray || has_negative_zero { merged(&values, corners, vertex_count) } else { values }
}

fn words(normal: Vec3, vertex: usize) -> [u64; 3] {
    let [x, y, z] = normal.map(|value| u64::from((value + 0.0).to_bits()));
    [x << 32 | y, z, vertex as u64]
}

fn merged(normals: &[f32], corners: &mut [Corner], vertex_count: usize) -> Vec<f32> {
    let mut table = Table::new();
    let mut found: Vec<Vec3> = Vec::new();
    for corner in corners.as_chunks_mut::<3>().0.as_flattened_mut() {
        if corner.position as usize >= vertex_count {
            continue;
        }
        let normal = point(normals, corner.normal as usize);
        let existing = table.index(words(normal, 0), found.len(), |index| found[index] == normal);
        if existing as usize == found.len() {
            found.push(normal);
        }
        corner.normal = existing;
    }
    found.into_flattened()
}

struct Normals {
    values: Vec<f32>,
    has_negative_zero: bool,
    table: Table,
    crowded: Vec<(usize, usize)>,
}

impl Normals {
    fn add(&mut self, vertex: usize, known: &[(u64, usize)], normal: Vec3) -> usize {
        if let Some((_, index)) = known.iter().find(|(_, index)| point(&self.values, *index) == normal) {
            return *index;
        }
        let index = if known.is_empty() { vertex } else { self.values.len() / 3 };
        if known.len() == KNOWN {
            let place = self.table.index(words(normal, vertex), self.crowded.len(), |place| {
                let (owner, index) = self.crowded[place];
                owner == vertex && point(&self.values, index) == normal
            });
            if let Some((_, index)) = self.crowded.get(place as usize) {
                return *index;
            }
            self.crowded.push((vertex, index));
        }
        if index == vertex {
            self.values[vertex * 3..vertex * 3 + 3].copy_from_slice(&normal);
        } else {
            self.values.extend_from_slice(&normal);
        }
        self.has_negative_zero |= normal.iter().any(|value| value.to_bits() == 1 << 31);
        index
    }
}

struct Near([[f32; MAX_FACES_PER_VERTEX]; 3]);

impl Near {
    fn set(&mut self, place: usize, face: Vec3) {
        for (row, value) in self.0.iter_mut().zip(face) {
            row[place] = value;
        }
    }

    fn get(&self, place: usize) -> Vec3 {
        let [x, y, z] = &self.0;
        [x[place], y[place], z[place]]
    }

    fn are_all_close(&mut self, count: usize) -> bool {
        for place in count..count.next_multiple_of(4) {
            self.set(place, self.get(0));
        }
        let [x, y, z] = &self.0;
        let lanes = x.as_chunks::<4>().0.iter().zip(y.as_chunks::<4>().0).zip(z.as_chunks::<4>().0);
        lanes.take(count.div_ceil(4)).all(|((x, y), z)| {
            (0..count).all(|place| {
                let face = self.get(place);
                let mut close = 0;
                for lane in 0..4 {
                    close += i32::from(dot([x[lane], y[lane], z[lane]], face) >= THRESHOLD);
                }
                close == 4
            })
        })
    }

    fn close(&self, face: Vec3, count: usize) -> u64 {
        (0..count).fold(0, |close, place| close | u64::from(dot(self.get(place), face) >= THRESHOLD) << place)
    }

    fn sum(&self, close: u64, count: usize) -> Vec3 {
        let mut sum = [0.0f32; 3];
        for place in (0..count).filter(|place| close >> place & 1 != 0) {
            let other = self.get(place);
            sum = [sum[0] + other[0], sum[1] + other[1], sum[2] + other[2]];
        }
        sum
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::source::ABSENT;

    fn plain(positions: &[f32], corners: &mut [Corner]) -> Vec<Vec3> {
        let whole = positions.len() / 3;
        let faces: Vec<Option<Vec3>> = corners
            .as_chunks::<3>()
            .0
            .iter()
            .map(|triangle| {
                if triangle.iter().any(|corner| corner.position as usize >= whole) {
                    return None;
                }
                let [a, b, c] = [0, 1, 2].map(|step| point(positions, triangle[step].position as usize));
                let normal = cross([b[0] - a[0], b[1] - a[1], b[2] - a[2]], [c[0] - a[0], c[1] - a[1], c[2] - a[2]]);
                let size = length(normal);
                Some(if size > 0.0 && size.is_finite() { normal.map(|value| value / size) } else { [0.0; 3] })
            })
            .collect();
        let mut found: Vec<Vec3> = Vec::new();
        for index in 0..faces.len() * 3 {
            let position = corners[index].position;
            if position as usize >= whole {
                continue;
            }
            let own = faces[index / 3].unwrap_or([0.0; 3]);
            let touching = (0..faces.len() * 3).filter(|other| corners[*other].position == position);
            let mut sum = [0.0f32; 3];
            for face in touching.filter_map(|other| faces[other / 3]).take(64).filter(|face| dot(*face, own) >= 0.6) {
                sum = [sum[0] + face[0], sum[1] + face[1], sum[2] + face[2]];
            }
            let normal = direction(sum);
            let same = found.iter().position(|known| *known == normal);
            corners[index].normal = same.unwrap_or(found.len()) as u32;
            if same.is_none() {
                found.push(normal);
            }
        }
        found
    }

    #[test]
    fn every_corner_has_the_normal_of_the_plain_way() {
        let mut seed = 1u32;
        let mut below = |limit: usize| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) as usize % limit
        };
        const HEIGHTS: [[f32; 4]; 4] =
            [[0.0; 4], [0.0, 0.1, 0.2, 0.3], [0.0, 1.0, -1.0, 2.0], [0.0, 1e-45, f32::NAN, f32::MAX]];
        let mut many = 0;
        for number in 0..3000 {
            let whole = 1 + below(12);
            let heights = HEIGHTS[number % 4];
            let positions: Vec<f32> =
                (0..whole).flat_map(|_| [below(4) as f32, below(4) as f32, heights[below(4)]]).collect();
            let count = below(if number % 10 == 0 { 700 } else { 60 });
            let spread = whole + usize::from(number % 7 == 0);
            let mut corners: Vec<Corner> = (0..count).map(|_| Corner::new(below(spread) as u32)).collect();
            let mut expected = corners.clone();
            let known = plain(&positions, &mut expected);
            let mut ordered = corners.clone();
            assert_eq!(generate(&positions, &mut ordered, true, 1), known.as_flattened(), "mesh {number}");
            assert_eq!(ordered, expected, "mesh {number}");
            let normals = generate(&positions, &mut corners, false, 2);
            many += usize::from(normals.len() / 3 > whole);
            let mut indices = std::collections::HashMap::new();
            for (corner, other) in corners.iter().zip(&expected) {
                assert_eq!(corner.normal == ABSENT, other.normal == ABSENT, "mesh {number}");
                if corner.normal != ABSENT {
                    let normal = point(&normals, corner.normal as usize);
                    assert_eq!(
                        normal.map(f32::to_bits),
                        known[other.normal as usize].map(f32::to_bits),
                        "mesh {number}"
                    );
                    let first = *indices.entry((corner.position, other.normal)).or_insert(corner.normal);
                    assert_eq!(corner.normal, first, "mesh {number}");
                }
            }
        }
        assert!(many > 1000);
    }
}
