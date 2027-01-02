#![forbid(unsafe_code)]

use std::num::NonZeroUsize;
use std::sync::{Mutex, PoisonError};
use std::thread;

pub const DEFAULT_MOST_TRIANGLES: NonZeroUsize = NonZeroUsize::new(100_000).unwrap();
const BASIS: [[f32; 3]; 3] = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
const MAX_MESHES: usize = 4096;
const MAX_VERTICES: usize = 1_500_000;
const MAX_TRIANGLES: usize = 2_000_000;
const TRIANGLES_PER_THREAD: usize = 16_384;
const PART: usize = 2048;
const INDICES: [u32; 18] = [0, 1, 4, 0, 4, 3, 1, 2, 5, 1, 5, 4, 2, 0, 3, 2, 3, 5];

#[derive(Clone, Copy, Debug)]
pub struct MeshInput<'a> {
    pub positions: &'a [f32],
    pub normals: &'a [f32],
    pub texcoords: &'a [f32],
    pub indices: &'a [u32],
    pub material: i32,
}

impl MeshInput<'_> {
    fn has_normals(&self) -> bool {
        self.normals.len() == self.positions.len()
    }

    fn has_texcoords(&self) -> bool {
        self.texcoords.len() == self.positions.len() / 3 * 2
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Mesh {
    pub positions: Vec<f32>,
    pub normals: Vec<f32>,
    pub texcoords: Vec<f32>,
    pub indices: Vec<u32>,
    pub material: i32,
}

impl Mesh {
    pub fn as_input(&self) -> MeshInput<'_> {
        MeshInput {
            positions: &self.positions,
            normals: &self.normals,
            texcoords: &self.texcoords,
            indices: &self.indices,
            material: self.material,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum WireframeError {
    LimitExceeded,
    AllocationFailed,
}

pub fn wireframe(
    meshes: &[MeshInput<'_>],
    half_width: f32,
    most_triangles: NonZeroUsize,
) -> Result<Vec<Mesh>, WireframeError> {
    if meshes.len() > MAX_MESHES {
        return Err(WireframeError::LimitExceeded);
    }
    let mut vertices = 0;
    let mut triangles = 0;
    for mesh in meshes {
        let count = mesh.positions.len() / 3;
        let faces = mesh.indices.len() / 3;
        if count > MAX_VERTICES - vertices || faces > MAX_TRIANGLES - triangles {
            return Err(WireframeError::LimitExceeded);
        }
        vertices += count;
        triangles += faces;
    }
    let step = triangles.div_ceil(most_triangles.get()).max(1);
    let mut result = reserved(meshes.len())?;
    let limit = (triangles / step / TRIANGLES_PER_THREAD).min(8);
    let workers = if limit < 2 {
        1
    } else {
        thread::available_parallelism().map_or(1, |n| n.get().min(limit))
    };
    let share = triangles / workers;
    let is_split = |mesh: &MeshInput| workers > 1 && mesh.indices.len() / 3 > share;
    for &mesh in meshes {
        let mut wire = allocate(mesh, step)?;
        if workers == 1 {
            expand(mesh, step, half_width, &mut wire);
            if wire.indices.is_empty() {
                continue;
            }
        } else if is_split(&mesh) {
            if wire.positions.capacity() >= 1_000_000 {
                wire.zero_parallel();
            } else {
                wire.zero();
            }
        }
        result.push(wire);
    }
    if workers > 1 {
        let mut jobs = Vec::new();
        for (&mesh, wire) in meshes.iter().zip(&mut result) {
            if is_split(&mesh) {
                jobs.extend(parts(mesh, step, wire));
            } else {
                jobs.push(Job::Whole(mesh, wire));
            }
        }
        let queue = Mutex::new(jobs.iter_mut());
        let work = || {
            loop {
                let job = queue.lock().unwrap_or_else(PoisonError::into_inner).next();
                match job {
                    Some(Job::Whole(mesh, wire)) => expand(*mesh, step, half_width, wire),
                    Some(Job::Part(part)) => part.kept = part.fill(step, half_width),
                    None => break,
                }
            }
        };
        thread::scope(|scope| {
            for _ in 1..workers {
                if thread::Builder::new().spawn_scoped(scope, work).is_err() {
                    break;
                }
            }
            work();
        });
        let kept: Vec<usize> = jobs
            .iter()
            .filter_map(|job| match job {
                Job::Whole(..) => None,
                Job::Part(part) => Some(part.kept),
            })
            .collect();
        drop(jobs);
        let mut kept = kept.into_iter();
        for (mesh, wire) in meshes.iter().zip(&mut result) {
            if is_split(mesh) {
                let count = (mesh.indices.len() / 3).div_ceil(step * PART);
                wire.close_gaps(kept.by_ref().take(count));
            }
        }
        result.retain(|wire| !wire.indices.is_empty());
    }
    Ok(result)
}

fn reserved<T>(len: usize) -> Result<Vec<T>, WireframeError> {
    let mut values = Vec::new();
    values
        .try_reserve_exact(len)
        .map_err(|_| WireframeError::AllocationFailed)?;
    Ok(values)
}

fn allocate(mesh: MeshInput<'_>, step: usize) -> Result<Mesh, WireframeError> {
    let capacity = (mesh.indices.len() / 3).div_ceil(step) * 6;
    Ok(Mesh {
        positions: reserved(capacity * 3)?,
        normals: reserved(if mesh.has_normals() { capacity * 3 } else { 0 })?,
        texcoords: reserved(if mesh.has_texcoords() {
            capacity * 2
        } else {
            0
        })?,
        indices: reserved(capacity * 3)?,
        material: mesh.material,
    })
}

impl Mesh {
    fn zero(&mut self) {
        for values in [&mut self.positions, &mut self.normals, &mut self.texcoords] {
            values.clear();
            values.resize(values.capacity(), 0.0);
        }
        self.indices.clear();
        self.indices.resize(self.indices.capacity(), 0);
    }

    fn zero_parallel(&mut self) {
        let positions = &mut self.positions;
        let normals = &mut self.normals;
        let texcoords = &mut self.texcoords;
        let indices = &mut self.indices;
        let mut fallback = [false; 3];
        thread::scope(|scope| {
            if normals.capacity() > 0
                && thread::Builder::new()
                    .spawn_scoped(scope, || {
                        normals.clear();
                        normals.resize(normals.capacity(), 0.0);
                    })
                    .is_err()
            {
                fallback[0] = true;
            }
            if texcoords.capacity() > 0
                && thread::Builder::new()
                    .spawn_scoped(scope, || {
                        texcoords.clear();
                        texcoords.resize(texcoords.capacity(), 0.0);
                    })
                    .is_err()
            {
                fallback[1] = true;
            }
            if thread::Builder::new()
                .spawn_scoped(scope, || {
                    indices.clear();
                    indices.resize(indices.capacity(), 0);
                })
                .is_err()
            {
                fallback[2] = true;
            }
            positions.clear();
            positions.resize(positions.capacity(), 0.0);
        });
        if fallback[0] {
            normals.clear();
            normals.resize(normals.capacity(), 0.0);
        }
        if fallback[1] {
            texcoords.clear();
            texcoords.resize(texcoords.capacity(), 0.0);
        }
        if fallback[2] {
            indices.clear();
            indices.resize(indices.capacity(), 0);
        }
    }

    fn close_gaps(&mut self, kept: impl Iterator<Item = usize>) {
        let mut lists = [
            (&mut self.positions, 18),
            (&mut self.normals, 18),
            (&mut self.texcoords, 12),
        ];
        let mut end = 0;
        for (number, kept) in kept.enumerate() {
            let start = number * PART;
            if end < start && kept > 0 {
                for (values, size) in &mut lists {
                    if !values.is_empty() {
                        values.copy_within(start * *size..(start + kept) * *size, end * *size);
                    }
                }
            }
            end += kept;
        }
        for (values, size) in lists {
            values.truncate(end * size);
        }
        self.indices.truncate(end * INDICES.len());
    }
}

enum Job<'a> {
    Whole(MeshInput<'a>, &'a mut Mesh),
    Part(Part<'a>),
}

struct Part<'a> {
    mesh: MeshInput<'a>,
    first: u32,
    positions: &'a mut [f32],
    normals: &'a mut [f32],
    texcoords: &'a mut [f32],
    indices: &'a mut [u32],
    kept: usize,
}

fn parts<'a>(
    mesh: MeshInput<'a>,
    step: usize,
    wire: &'a mut Mesh,
) -> impl Iterator<Item = Job<'a>> {
    let mut positions = wire.positions.chunks_mut(PART * 18);
    let mut normals = wire.normals.chunks_mut(PART * 18);
    let mut texcoords = wire.texcoords.chunks_mut(PART * 12);
    let outputs = wire.indices.chunks_mut(PART * INDICES.len());
    let inputs = mesh.indices.as_chunks::<3>().0.chunks(step * PART);
    inputs
        .zip(outputs)
        .zip(0..)
        .map(move |((input, indices), number)| {
            Job::Part(Part {
                mesh: MeshInput {
                    indices: input.as_flattened(),
                    ..mesh
                },
                first: number * PART as u32,
                positions: positions.next().unwrap_or_default(),
                normals: normals.next().unwrap_or_default(),
                texcoords: texcoords.next().unwrap_or_default(),
                indices,
                kept: 0,
            })
        })
}

impl Part<'_> {
    fn fill(&mut self, step: usize, half_width: f32) -> usize {
        let kept = match (self.mesh.has_normals(), self.mesh.has_texcoords()) {
            (true, true) => expand_slices::<true, true>(
                self.mesh,
                step,
                half_width,
                self.positions,
                self.normals,
                self.texcoords,
            ),
            (true, false) => expand_slices::<true, false>(
                self.mesh,
                step,
                half_width,
                self.positions,
                self.normals,
                self.texcoords,
            ),
            (false, true) => expand_slices::<false, true>(
                self.mesh,
                step,
                half_width,
                self.positions,
                self.normals,
                self.texcoords,
            ),
            (false, false) => expand_slices::<false, false>(
                self.mesh,
                step,
                half_width,
                self.positions,
                self.normals,
                self.texcoords,
            ),
        };
        for (face, base) in self.indices.as_chunks_mut().0.iter_mut().zip(self.first..) {
            *face = INDICES.map(|index| base * 6 + index);
        }
        kept
    }
}

fn expand_slices<const HAS_NORMALS: bool, const HAS_TEXCOORDS: bool>(
    mesh: MeshInput<'_>,
    step: usize,
    half_width: f32,
    out_positions: &mut [f32],
    out_normals: &mut [f32],
    out_texcoords: &mut [f32],
) -> usize {
    let (positions, _) = mesh.positions.as_chunks::<3>();
    let count = positions.len();
    let (normals, _) = mesh.normals.as_chunks::<3>();
    let normals = if HAS_NORMALS { &normals[..count] } else { normals };
    let (texcoords, _) = mesh.texcoords.as_chunks::<2>();
    let texcoords = if HAS_TEXCOORDS {
        &texcoords[..count]
    } else {
        texcoords
    };
    let (triangles, _) = mesh.indices.as_chunks::<3>();
    let (pos_out, _) = out_positions.as_chunks_mut::<18>();
    let (nrm_out, _) = out_normals.as_chunks_mut::<18>();
    let (uv_out, _) = out_texcoords.as_chunks_mut::<12>();
    let mut kept = 0usize;
    for triangle in triangles.iter().step_by(step) {
        let [a, b, c] = [triangle[0] as usize, triangle[1] as usize, triangle[2] as usize];
        if a >= count || b >= count || c >= count {
            continue;
        }
        let corners = [positions[a], positions[b], positions[c]];
        let Some(inner) = inner_weights(corners, half_width) else {
            continue;
        };
        write_frame(&mut pos_out[kept], outer_positions(corners), corners, inner);
        if HAS_NORMALS {
            let corners = [normals[a], normals[b], normals[c]];
            write_frame(
                &mut nrm_out[kept],
                BASIS.map(|weight| mix(corners, weight)),
                corners,
                inner,
            );
        }
        if HAS_TEXCOORDS {
            let corners = [texcoords[a], texcoords[b], texcoords[c]];
            write_frame(
                &mut uv_out[kept],
                BASIS.map(|weight| mix(corners, weight)),
                corners,
                inner,
            );
        }
        kept += 1;
    }
    kept
}

#[inline(always)]
fn write_frame<const N: usize, const M: usize>(
    output: &mut [f32; M],
    [a, b, c]: [[f32; N]; 3],
    corners: [[f32; N]; 3],
    weights: [[f32; 3]; 3],
) {
    let [d, e, f] = weights.map(|weight| mix(corners, weight));
    output.copy_from_slice([a, b, c, d, e, f].as_flattened());
}

fn expand(mesh: MeshInput<'_>, step: usize, half_width: f32, wire: &mut Mesh) {
    let (positions, _) = mesh.positions.as_chunks::<3>();
    let (normals, _) = mesh.normals.as_chunks::<3>();
    let (texcoords, _) = mesh.texcoords.as_chunks::<2>();
    let (triangles, _) = mesh.indices.as_chunks::<3>();
    for triangle in triangles.iter().step_by(step) {
        let [a, b, c] = triangle.map(|index| index as usize);
        let (Some(&a_position), Some(&b_position), Some(&c_position)) =
            (positions.get(a), positions.get(b), positions.get(c))
        else {
            continue;
        };
        let corners = [a_position, b_position, c_position];
        let Some(inner) = inner_weights(corners, half_width) else {
            continue;
        };

        let base = (wire.positions.len() / 3) as u32;
        append_frame(
            &mut wire.positions,
            outer_positions(corners),
            corners,
            inner,
        );
        if mesh.has_normals() {
            let corners = [normals[a], normals[b], normals[c]];
            append_frame(
                &mut wire.normals,
                BASIS.map(|weight| mix(corners, weight)),
                corners,
                inner,
            );
        }
        if mesh.has_texcoords() {
            let corners = [texcoords[a], texcoords[b], texcoords[c]];
            append_frame(
                &mut wire.texcoords,
                BASIS.map(|weight| mix(corners, weight)),
                corners,
                inner,
            );
        }
        wire.indices
            .extend_from_slice(&INDICES.map(|index| base + index));
    }
}

#[inline(always)]
fn outer_positions(corners: [[f32; 3]; 3]) -> [[f32; 3]; 3] {
    let zero = std::array::from_fn::<_, 3, _>(|i| {
        let bits = corners[0][i].to_bits() & corners[1][i].to_bits() & corners[2][i].to_bits();
        f32::from_bits(bits & 0x8000_0000)
    });
    corners.map(|corner| std::array::from_fn(|i| corner[i] + zero[i]))
}

#[inline(always)]
fn inner_weights([a, b, c]: [[f32; 3]; 3], half_width: f32) -> Option<[[f32; 3]; 3]> {
    let ab = sub(b, a);
    let ac = sub(c, a);
    let sides = [length(sub(ac, ab)), length(ac), length(ab)];
    let around = sum(sides);
    let area = length([
        ab[1] * ac[2] - ab[2] * ac[1],
        ab[2] * ac[0] - ab[0] * ac[2],
        ab[0] * ac[1] - ab[1] * ac[0],
    ]);
    if area.partial_cmp(&0.0) != Some(std::cmp::Ordering::Greater) || !around.is_finite() {
        return None;
    }
    let share = half_width * around / area;
    let share = if share < 0.45 { share } else { 0.45 };
    let weights = sides.map(|side| side / around * share);
    let inner = std::array::from_fn(|corner| {
        let mut weight = weights;
        weight[corner] += 1.0 - share;
        weight
    });
    Some(inner)
}

#[inline(always)]
fn append_frame<const N: usize>(
    output: &mut Vec<f32>,
    [a, b, c]: [[f32; N]; 3],
    corners: [[f32; N]; 3],
    weights: [[f32; 3]; 3],
) {
    let [d, e, f] = weights.map(|weight| mix(corners, weight));
    output.extend_from_slice([a, b, c, d, e, f].as_flattened());
}

#[inline(always)]
fn mix<const N: usize>(corners: [[f32; N]; 3], weights: [f32; 3]) -> [f32; N] {
    std::array::from_fn(|i| {
        sum([
            corners[0][i] * weights[0],
            corners[1][i] * weights[1],
            corners[2][i] * weights[2],
        ])
    })
}

#[inline(always)]
fn sub(a: [f32; 3], b: [f32; 3]) -> [f32; 3] {
    std::array::from_fn(|i| a[i] - b[i])
}

#[inline(always)]
fn length(v: [f32; 3]) -> f32 {
    sum(v.map(|value| value * value)).sqrt()
}

#[inline(always)]
fn sum([x, y, z]: [f32; 3]) -> f32 {
    (x + y) + z
}

#[cfg(test)]
mod tests {
    use super::*;

    fn triangle() -> Mesh {
        Mesh {
            positions: vec![0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.0, 0.0],
            normals: [0.0, 0.0, 1.0].repeat(3),
            texcoords: vec![0.0, 0.0, 1.0, 0.0, 0.0, 1.0],
            indices: vec![0, 1, 2],
            material: 3,
        }
    }

    #[test]
    fn zero_reuses_reserved_buffers() {
        let source = triangle();
        let mut wire = allocate(source.as_input(), 1).unwrap();
        for values in [&mut wire.positions, &mut wire.normals, &mut wire.texcoords] {
            values.push(1.0);
        }
        wire.indices.push(1);
        let buffers = [&wire.positions, &wire.normals, &wire.texcoords]
            .map(|values| (values.as_ptr(), values.capacity()));
        let indices = (wire.indices.as_ptr(), wire.indices.capacity());

        wire.zero();

        for (values, (pointer, capacity)) in [&wire.positions, &wire.normals, &wire.texcoords]
            .into_iter()
            .zip(buffers)
        {
            assert!(capacity > 0);
            assert_eq!(values.as_ptr(), pointer);
            assert_eq!(values.capacity(), capacity);
            assert_eq!(values.len(), capacity);
            assert!(values.iter().all(|value| value.to_bits() == 0));
        }
        assert!(indices.1 > 0);
        assert_eq!(wire.indices.as_ptr(), indices.0);
        assert_eq!(wire.indices.capacity(), indices.1);
        assert_eq!(wire.indices.len(), indices.1);
        assert!(wire.indices.iter().all(|&value| value == 0));

        let mut bare = allocate(
            MeshInput {
                normals: &[],
                texcoords: &[],
                ..source.as_input()
            },
            1,
        )
        .unwrap();
        bare.zero();
        assert!(bare.normals.is_empty());
        assert!(bare.texcoords.is_empty());
    }

    #[test]
    fn expands_outer_and_inner_vertices_with_material_and_attributes() {
        let source = triangle();
        let meshes = wireframe(&[source.as_input()], 0.05, DEFAULT_MOST_TRIANGLES).unwrap();
        let result = &meshes[0];
        assert_eq!(result.material, 3);
        assert_eq!(result.indices, INDICES);
        assert_eq!(&result.positions[..9], source.positions);
        assert_eq!(&result.texcoords[..6], source.texcoords);
        assert_eq!(result.normals, [0.0, 0.0, 1.0].repeat(6));
        assert_ne!(&result.positions[9..], source.positions);
    }

    #[test]
    fn outer_zero_is_negative_only_if_all_three_signs_are_negative() {
        let corners = [[-0.0, -0.0, 0.0], [-1.0, 1.0, -1.0], [-2.0, -2.0, -2.0]];
        let outer = outer_positions(corners);
        assert_eq!(outer[0].map(f32::to_bits), [(-0.0f32).to_bits(), 0, 0]);
        assert_eq!(outer[1..], corners[1..]);
    }

    #[test]
    fn sampling_uses_total_triangle_count_and_restarts_at_each_mesh() {
        let mut left = triangle();
        left.indices = [0, 1, 2].repeat(3);
        let mut right = left.clone();
        right.material = -1;
        let result = wireframe(
            &[left.as_input(), right.as_input()],
            0.125,
            NonZeroUsize::new(2).unwrap(),
        )
        .unwrap();
        assert_eq!(result.len(), 2);
        assert_eq!(result[0].indices, INDICES);
        assert_eq!(result[1].indices, INDICES);
        assert_eq!(result[1].material, -1);
    }

    #[test]
    fn retains_only_valid_sampled_triangles_and_complete_attributes() {
        let mut thin = triangle();
        thin.indices = vec![0, 0, 2, 1, 7, 0, 0, 1, 2, 0, 1];
        thin.texcoords.truncate(5);
        thin.normals.push(0.0);
        let empty = Mesh {
            indices: vec![0, 0, 0],
            ..thin.clone()
        };
        let result = wireframe(
            &[empty.as_input(), thin.as_input()],
            0.1,
            DEFAULT_MOST_TRIANGLES,
        )
        .unwrap();
        assert_eq!(result.len(), 1);
        assert_eq!(result[0].indices, INDICES);
        assert!(result[0].normals.is_empty());
        assert!(result[0].texcoords.is_empty());
    }

    #[test]
    fn keeps_material_order_across_large_meshes_and_skips_empty_parts() {
        let mut face = triangle();
        face.indices = [0, 1, 2, 0, 0, 0].repeat(16_385);
        face.indices.extend([0, 0, 0]);
        let empty = MeshInput {
            indices: &[],
            ..face.as_input()
        };
        let last = MeshInput {
            material: 7,
            ..face.as_input()
        };
        let meshes = [face.as_input(), empty, last];
        let result = wireframe(&meshes, 0.1, NonZeroUsize::new(50_000).unwrap()).unwrap();
        assert_eq!(result.len(), 2);
        assert_eq!([result[0].material, result[1].material], [3, 7]);
        for mesh in result {
            assert_eq!(mesh.indices.len(), 16_385 * INDICES.len());
        }
    }

    #[test]
    fn one_large_mesh_in_parts_equals_the_same_mesh_in_one_go() {
        let mut face = triangle();
        for index in 0..40_000 {
            let is_skipped = index % 7 == 0 || (PART * 2..PART * 4).contains(&index);
            face.indices
                .extend(if is_skipped { [0, 0, 9] } else { [2, 0, 1] });
        }
        for normals in [face.normals.clone(), Vec::new()] {
            face.normals = normals;
            let mut whole = allocate(face.as_input(), 1).unwrap();
            expand(face.as_input(), 1, 0.1, &mut whole);
            let small = triangle();
            let meshes = [small.as_input(), face.as_input(), small.as_input()];
            let result = wireframe(&meshes, 0.1, DEFAULT_MOST_TRIANGLES).unwrap();
            assert_eq!(result.len(), 3);
            assert!(result[1] == whole);
            assert_eq!(result[0], result[2]);
        }
    }

    #[test]
    fn rejects_inputs_over_the_geometry_limits() {
        let source = triangle();
        let many_meshes = vec![source.as_input(); MAX_MESHES + 1];
        assert_eq!(
            wireframe(&many_meshes, 0.1, DEFAULT_MOST_TRIANGLES),
            Err(WireframeError::LimitExceeded),
        );
    }
}
