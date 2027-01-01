use crate::assembly::Assembly;
use crate::cursor::{ByteCursor, key};
use crate::error::Error;
use crate::math::{self, IDENTITY, Mat3, Vec3};
use crate::parallel::{parts, share};
use crate::payload::Mesh;
use std::ops::Range;

const HEADER: usize = 84;
const FACET: usize = 50;
const SMALL_LETTERS: u64 = 0x2020_2020_2020_2020;

struct Placement {
    matrix: Mat3,
}

impl Placement {
    fn new() -> Placement {
        Placement { matrix: math::normal_transform(&IDENTITY).0 }
    }

    #[inline(always)]
    fn position(&self, point: Vec3) -> [f32; 3] {
        let moved = math::mul_vec4(&IDENTITY, [point[0], point[1], point[2], 1.0]);
        [moved[0], moved[1], moved[2]]
    }

    #[inline(always)]
    fn normal(&self, normal: Vec3, a: Vec3, b: Vec3, c: Vec3) -> Vec3 {
        let given = math::is_finite(normal) && normal != [0.0; 3];
        let facet = if given {
            normal
        } else {
            let edge = |p: Vec3, q: Vec3| [p[0] - q[0], p[1] - q[1], p[2] - q[2]];
            math::direction(math::cross(edge(b, a), edge(c, a)))
        };
        math::direction(math::mul_vec3(&self.matrix, facet))
    }
}

fn facet_count(bytes: &[u8]) -> Option<usize> {
    let count = bytes.get(80..84)?;
    Some(u32::from_le_bytes([count[0], count[1], count[2], count[3]]) as usize)
}

fn keyword(words: &ByteCursor, word: Range<usize>) -> u64 {
    words.key_of(word) | SMALL_LETTERS
}

fn is_binary(bytes: &[u8]) -> bool {
    if facet_count(bytes).is_some_and(|count| bytes.len() == HEADER + count * FACET) {
        return true;
    }
    let mut cursor = ByteCursor::new(bytes, 0);
    match cursor.word() {
        Some(first) => keyword(&cursor, first) != key(b"solid") | SMALL_LETTERS,
        None => true,
    }
}

pub fn read(bytes: &[u8], assembly: &mut Assembly, threads: usize) -> Result<(), Error> {
    let mut mesh =
        if is_binary(bytes) { read_binary(bytes, assembly, threads)? } else { read_ascii(bytes, assembly, threads)? };
    if mesh.indices.is_empty() && facet_count(bytes).is_some_and(|count| count <= (bytes.len() - HEADER) / FACET) {
        mesh = read_binary(bytes, assembly, threads)?;
    }
    let material = assembly.default_material()?;
    assembly.add_unindexed(Mesh { material, ..mesh })
}

fn empty() -> Mesh {
    Mesh {
        positions: Vec::new(),
        normals: Vec::new(),
        texcoords: Vec::new(),
        indices: Vec::new(),
        material: 0,
        joint_indices: Vec::new(),
        joint_weights: Vec::new(),
    }
}

fn floats<const N: usize>(bytes: &[u8]) -> [f32; N] {
    let mut out = [0.0; N];
    for (slot, word) in out.iter_mut().zip(bytes.as_chunks::<4>().0) {
        *slot = f32::from_le_bytes(*word);
    }
    out
}

fn read_binary(bytes: &[u8], assembly: &Assembly, threads: usize) -> Result<Mesh, Error> {
    let limits = assembly.limits();
    let count = facet_count(bytes).ok_or(Error::Malformed)?;
    if count > limits.max_triangles || count > limits.max_vertices / 3 {
        return Err(Error::TooComplex);
    }
    if count > (bytes.len() - HEADER) / FACET {
        return Err(Error::Malformed);
    }
    let mut mesh = empty();
    mesh.positions = vec![0.0; count * 9];
    mesh.normals = vec![0.0; count * 9];
    let facets = bytes[HEADER..HEADER + count * FACET].as_chunks::<FACET>().0;
    let positions = mesh.positions.as_chunks_mut::<9>().0;
    let normals = mesh.normals.as_chunks_mut::<9>().0;
    let mut results = [Ok(()); 8];
    let workers = parts(threads, count, 1 << 15).min(results.len());
    if workers == 1 {
        read_facets(facets, positions, normals)?;
        mesh.indices = (0..count as u32 * 3).collect();
    } else {
        let block = count.div_ceil(workers).max(1);
        std::thread::scope(|scope| {
            let blocks = facets.chunks(block).zip(positions.chunks_mut(block)).zip(normals.chunks_mut(block));
            for (((input, points), directions), result) in blocks.zip(&mut results) {
                share(scope, move || *result = read_facets(input, points, directions));
            }
            mesh.indices = (0..count as u32 * 3).collect();
        });
        for result in results {
            result?;
        }
    }
    Ok(mesh)
}

fn read_facets(facets: &[[u8; FACET]], positions: &mut [[f32; 9]], normals: &mut [[f32; 9]]) -> Result<(), Error> {
    let placement = Placement::new();
    let mut finite = true;
    for ((facet, positions), normals) in facets.iter().zip(positions).zip(normals) {
        let values: [f32; 12] = floats(&facet[..48]);
        let (normal, a, b, c) = (
            [values[0], values[1], values[2]],
            [values[3], values[4], values[5]],
            [values[6], values[7], values[8]],
            [values[9], values[10], values[11]],
        );
        for (corner, point) in [a, b, c].into_iter().enumerate() {
            let moved = placement.position(point);
            finite &= moved.iter().all(|value| value.is_finite());
            positions[corner * 3..corner * 3 + 3].copy_from_slice(&moved);
        }
        let facet_normal = placement.normal(normal, a, b, c);
        for corner in 0..3 {
            normals[corner * 3..corner * 3 + 3].copy_from_slice(&facet_normal);
        }
    }
    if !finite {
        return Err(Error::Malformed);
    }
    Ok(())
}

fn vector(words: &mut ByteCursor, limit: usize) -> Option<Vec3> {
    let x = words.float_in(limit)?;
    let y = words.float_in(limit)?;
    let z = words.float_in(limit)?;
    Some([x, y, z])
}

const FACET_KEY: u64 = key(b"facet") | SMALL_LETTERS;
const VERTEX_KEY: u64 = key(b"vertex") | SMALL_LETTERS;
const END_KEY: u64 = key(b"endfacet") | SMALL_LETTERS;
const PARALLEL_BYTES: usize = 1 << 20;

struct Chunk {
    positions: Vec<f32>,
    normals: Vec<f32>,
    triangles: usize,
    finite: bool,
    limit_hit: bool,
    error: Option<Error>,
}

fn is_line_start(bytes: &[u8], at: usize) -> bool {
    at == 0 || bytes[at - 1] == 10 || (bytes[at - 1] == 13 && bytes.get(at) != Some(&10))
}

fn starts_facet(bytes: &[u8], start: usize, end: usize) -> bool {
    let mut words = ByteCursor::new(bytes, start);
    words.word_in(end).is_some_and(|word| keyword(&words, word) == FACET_KEY)
}

fn split(bytes: &[u8], parts: usize) -> Vec<usize> {
    let mut bounds = vec![0];
    for part in 1..parts {
        let mut at = (bytes.len() / parts * part).max(*bounds.last().unwrap_or(&0));
        while at < bytes.len() && !is_line_start(bytes, at) {
            at += 1;
        }
        let mut cursor = ByteCursor::new(bytes, at);
        let mut found = None;
        while let Some(line) = cursor.line() {
            if starts_facet(bytes, line.start, line.end) {
                found = Some(line.start);
                break;
            }
        }
        match found {
            Some(start) if start > *bounds.last().unwrap_or(&0) => bounds.push(start),
            _ => break,
        }
    }
    bounds.push(bytes.len());
    bounds
}

fn parse_chunk(bytes: &[u8], range: Range<usize>, cap: usize, placement: &Placement) -> Chunk {
    let mut cursor = ByteCursor::within(bytes, range.clone());
    let reserve = (range.len() / 48 + 1).min(cap);
    let mut chunk = Chunk {
        positions: Vec::with_capacity(reserve * 9),
        normals: Vec::with_capacity(reserve * 9),
        triangles: 0,
        finite: true,
        limit_hit: false,
        error: None,
    };
    let mut normal = [0.0f32; 3];
    let mut triangle = [[0.0f32; 3]; 3];
    let mut filled = 0;
    while let Some(line) = cursor.line() {
        let mut words = ByteCursor::new(bytes, line.start);
        let Some(word) = words.word_in(line.end) else {
            continue;
        };
        match keyword(&words, word) {
            FACET_KEY => {
                words.word_in(line.end);
                normal = vector(&mut words, line.end).unwrap_or([0.0; 3]);
                filled = 0;
            }
            VERTEX_KEY => {
                let Some(point) = vector(&mut words, line.end) else {
                    chunk.error = Some(Error::Malformed);
                    break;
                };
                if filled >= 3 {
                    chunk.error = Some(Error::Malformed);
                    break;
                }
                triangle[filled] = point;
                filled += 1;
            }
            END_KEY => {
                if filled != 3 {
                    chunk.error = Some(Error::Malformed);
                    break;
                }
                if chunk.triangles >= cap {
                    chunk.limit_hit = true;
                    break;
                }
                for point in triangle {
                    let moved = placement.position(point);
                    chunk.finite &= moved.iter().all(|value| value.is_finite());
                    chunk.positions.extend_from_slice(&moved);
                }
                let facet = placement.normal(normal, triangle[0], triangle[1], triangle[2]);
                for _ in 0..3 {
                    chunk.normals.extend_from_slice(&facet);
                }
                chunk.triangles += 1;
                filled = 0;
            }
            _ => {}
        }
    }
    chunk
}

fn read_ascii(bytes: &[u8], assembly: &Assembly, threads: usize) -> Result<Mesh, Error> {
    let limits = assembly.limits();
    let placement = Placement::new();
    let cap = limits.max_triangles.min(limits.max_vertices / 3);
    let parts = match threads {
        0 if bytes.len() >= PARALLEL_BYTES => {
            std::thread::available_parallelism().map_or(1, |count| count.get()).min(8)
        }
        0 => 1,
        count => count,
    };
    let bounds = split(bytes, parts);
    let mut chunks: Vec<Chunk> = if bounds.len() > 2 {
        let mut chunks: Vec<Option<Chunk>> = Vec::new();
        chunks.resize_with(bounds.len() - 1, || None);
        std::thread::scope(|scope| {
            for (slot, pair) in chunks.iter_mut().zip(bounds.windows(2)) {
                let (placement, range) = (&placement, pair[0]..pair[1]);
                share(scope, move || *slot = Some(parse_chunk(bytes, range, cap, placement)));
            }
        });
        chunks.into_iter().flatten().collect()
    } else {
        vec![parse_chunk(bytes, 0..bytes.len(), cap, &placement)]
    };
    let mut offset = 0;
    for chunk in &chunks {
        if chunk.limit_hit || offset + chunk.triangles > cap {
            return Err(Error::TooComplex);
        }
        if let Some(error) = chunk.error {
            return Err(error);
        }
        offset += chunk.triangles;
    }
    if !chunks.iter().all(|chunk| chunk.finite) {
        return Err(Error::Malformed);
    }
    let mut mesh = empty();
    if chunks.len() == 1 {
        let only = chunks.swap_remove(0);
        mesh.positions = only.positions;
        mesh.normals = only.normals;
    } else {
        mesh.positions.reserve_exact(offset * 9);
        mesh.normals.reserve_exact(offset * 9);
        for chunk in chunks {
            mesh.positions.extend_from_slice(&chunk.positions);
            mesh.normals.extend_from_slice(&chunk.normals);
        }
    }
    mesh.indices = (0..(mesh.positions.len() / 3) as u32).collect();
    Ok(mesh)
}
