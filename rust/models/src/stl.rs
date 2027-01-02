use crate::assembly::Assembly;
use crate::cursor::{ByteCursor, key, without_byte_order_mark};
use crate::error::Error;
use crate::math::{self, Vec3};
use crate::numbers::is_space;
use crate::parallel::{parts, share};
use crate::payload::Mesh;
use std::ops::Range;

const HEADER: usize = 84;
const FACET: usize = 50;
const SMALL_LETTERS: u64 = 0x2020_2020_2020_2020;
const INFINITY_BITS: u32 = f32::INFINITY.to_bits();
const MAGNITUDE_MASK: u32 = 0x7fff_ffff;
const POW10_F32: [f32; 11] = [1.0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10];
const POW10_F64: [f64; 23] = [
    1.0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19,
    1e20, 1e21, 1e22,
];

#[inline(always)]
fn identity_vec3(v: Vec3) -> Vec3 {
    [v[0] + 0.0, v[1] + 0.0, v[2] + 0.0]
}

#[inline(always)]
fn normal_identity(v: Vec3) -> Vec3 {
    if (v[0].to_bits() & v[1].to_bits() & v[2].to_bits() & 0x8000_0000) != 0 {
        v
    } else {
        identity_vec3(v)
    }
}

#[inline(always)]
fn magnitude_max(current: u32, v: Vec3) -> u32 {
    current
        .max(v[0].to_bits() & MAGNITUDE_MASK)
        .max(v[1].to_bits() & MAGNITUDE_MASK)
        .max(v[2].to_bits() & MAGNITUDE_MASK)
}

#[inline(always)]
fn unit_direction(v: Vec3) -> Vec3 {
    let squared = math::dot(v, v);
    if squared == 1.0 {
        v
    } else {
        let length = squared.sqrt();
        if length > 0.0 && length.is_finite() {
            [v[0] / length, v[1] / length, v[2] / length]
        } else {
            [0.0, 1.0, 0.0]
        }
    }
}

#[inline(always)]
fn facet_normal(normal: Vec3, a: Vec3, b: Vec3, c: Vec3) -> Vec3 {
    let m0 = normal[0].to_bits() & MAGNITUDE_MASK;
    let m1 = normal[1].to_bits() & MAGNITUDE_MASK;
    let m2 = normal[2].to_bits() & MAGNITUDE_MASK;
    if m0.max(m1).max(m2) < INFINITY_BITS && (m0 | m1 | m2) != 0 {
        return unit_direction(normal_identity(normal));
    }
    let ab = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
    let ac = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
    unit_direction(normal_identity(unit_direction(math::cross(ab, ac))))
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
    let could_be_binary = facet_count(bytes).is_some_and(|count| count <= (bytes.len() - HEADER) / FACET);
    let bytes = if could_be_binary { bytes } else { without_byte_order_mark(bytes) };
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

#[inline(always)]
fn read_f32_le(facet: &[u8; FACET], at: usize) -> f32 {
    f32::from_le_bytes([facet[at], facet[at + 1], facet[at + 2], facet[at + 3]])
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
    let mut largest = 0u32;
    for ((facet, position), normal_out) in facets.iter().zip(positions).zip(normals) {
        let normal = [read_f32_le(facet, 0), read_f32_le(facet, 4), read_f32_le(facet, 8)];
        let a = [read_f32_le(facet, 12), read_f32_le(facet, 16), read_f32_le(facet, 20)];
        let b = [read_f32_le(facet, 24), read_f32_le(facet, 28), read_f32_le(facet, 32)];
        let c = [read_f32_le(facet, 36), read_f32_le(facet, 40), read_f32_le(facet, 44)];
        let ma = identity_vec3(a);
        let mb = identity_vec3(b);
        let mc = identity_vec3(c);
        largest = magnitude_max(largest, ma);
        largest = magnitude_max(largest, mb);
        largest = magnitude_max(largest, mc);
        *position = [ma[0], ma[1], ma[2], mb[0], mb[1], mb[2], mc[0], mc[1], mc[2]];
        let n = facet_normal(normal, a, b, c);
        *normal_out = [n[0], n[1], n[2], n[0], n[1], n[2], n[0], n[1], n[2]];
    }
    if largest >= INFINITY_BITS {
        return Err(Error::Malformed);
    }
    Ok(())
}

#[inline(always)]
fn is_line_space(byte: u8) -> bool {
    byte == 32 || byte == 9 || byte == 11 || byte == 12
}

#[inline(always)]
fn has_byte(word: u64, byte: u8) -> bool {
    let pattern = word ^ (u64::from(byte) * 0x0101_0101_0101_0101);
    pattern.wrapping_sub(0x0101_0101_0101_0101) & !pattern & 0x8080_8080_8080_8080 != 0
}

#[inline(always)]
fn line_end(bytes: &[u8], mut index: usize) -> usize {
    let end = bytes.len();
    if index < end && (bytes[index] == 10 || bytes[index] == 13) {
        return index;
    }
    while index + 8 <= end {
        let word = u64::from_le_bytes([
            bytes[index],
            bytes[index + 1],
            bytes[index + 2],
            bytes[index + 3],
            bytes[index + 4],
            bytes[index + 5],
            bytes[index + 6],
            bytes[index + 7],
        ]);
        if has_byte(word, 10) || has_byte(word, 13) {
            break;
        }
        index += 8;
    }
    while index < end && bytes[index] != 10 && bytes[index] != 13 {
        index += 1;
    }
    index
}

#[inline(always)]
fn next_line(bytes: &[u8], mut index: usize) -> usize {
    let end = bytes.len();
    if index < end && bytes[index] == 13 {
        index += 1;
    }
    if index < end && bytes[index] == 10 {
        index += 1;
    }
    index
}

#[inline(always)]
fn parse_4_digits(bytes: &[u8]) -> Option<u64> {
    let v = u32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]);
    let d = v.wrapping_sub(0x3030_3030);
    if ((d | d.wrapping_add(0x0606_0606)) & 0xf0f0_f0f0) != 0 {
        return None;
    }
    let val = (d * 10 + (d >> 8)) & 0x00ff_00ff;
    let val = (val * 100 + (val >> 16)) & 0x0000_ffff;
    Some(u64::from(val))
}

#[inline(always)]
fn parse_frac_digits(bytes: &[u8], mut index: usize, mut mantissa: u64) -> (usize, u64) {
    let end = bytes.len();
    if index + 4 <= end
        && let Some(chunk) = parse_4_digits(&bytes[index..index + 4])
    {
        mantissa = mantissa.wrapping_mul(10_000).wrapping_add(chunk);
        index += 4;
    }
    while index < end {
        let digit = bytes[index].wrapping_sub(b'0');
        if digit >= 10 {
            break;
        }
        mantissa = mantissa.wrapping_mul(10).wrapping_add(u64::from(digit));
        index += 1;
    }
    (index, mantissa)
}

#[inline(always)]
fn parse_f32_fast(bytes: &[u8], offset: &mut usize) -> Option<f32> {
    let end = bytes.len();
    let mut index = *offset;
    while index < end && is_line_space(bytes[index]) {
        index += 1;
    }
    let start = index;
    if index >= end || bytes[index] == 10 || bytes[index] == 13 {
        return None;
    }
    let negative = bytes[index] == b'-';
    if negative || bytes[index] == b'+' {
        index += 1;
    }
    let whole_start = index;
    let mut mantissa: u64 = 0;
    while index < end {
        let digit = bytes[index].wrapping_sub(b'0');
        if digit >= 10 {
            break;
        }
        mantissa = mantissa.wrapping_mul(10).wrapping_add(u64::from(digit));
        index += 1;
    }
    let mut digits = index - whole_start;
    let mut exponent: i64 = 0;
    if index < end && bytes[index] == b'.' {
        index += 1;
        let frac_start = index;
        (index, mantissa) = parse_frac_digits(bytes, index, mantissa);
        let frac_digits = index - frac_start;
        if frac_digits == 0 {
            *offset = start;
            return None;
        }
        exponent = -(frac_digits as i64);
        digits += frac_digits;
    }
    if digits == 0 || digits > 18 || mantissa > (1u64 << 53) {
        *offset = start;
        return None;
    }
    if index < end && (bytes[index] | 32) == b'e' {
        index += 1;
        let exp_neg = if index < end && (bytes[index] == b'-' || bytes[index] == b'+') {
            let neg = bytes[index] == b'-';
            index += 1;
            neg
        } else {
            false
        };
        let exp_start = index;
        let mut power: i64 = 0;
        while index < end {
            let digit = bytes[index].wrapping_sub(b'0');
            if digit >= 10 {
                break;
            }
            if power < 1000 {
                power = power * 10 + i64::from(digit);
            }
            index += 1;
        }
        if index == exp_start {
            *offset = start;
            return None;
        }
        exponent += if exp_neg { -power } else { power };
    }
    if !(index >= end || is_space(bytes[index])) || exponent.abs() > 22 {
        *offset = start;
        return None;
    }
    *offset = index;
    if mantissa <= (1u64 << 24) && (-10..=10).contains(&exponent) {
        let size = if exponent < 0 {
            mantissa as f32 / POW10_F32[(-exponent) as usize]
        } else {
            mantissa as f32 * POW10_F32[exponent as usize]
        };
        return Some(if negative { -size } else { size });
    }
    let size = if exponent < 0 {
        mantissa as f64 / POW10_F64[(-exponent) as usize]
    } else {
        mantissa as f64 * POW10_F64[exponent as usize]
    };
    let value = if negative { -size } else { size };
    if value.to_bits() & 0x1fff_ffff != 0x1000_0000 && (value == 0.0 || value.abs() >= 1e-30) {
        return Some(value as f32);
    }
    *offset = start;
    None
}

#[cold]
#[inline(never)]
fn parse_f32_slow(bytes: &[u8], offset: &mut usize) -> Option<f32> {
    let limit = line_end(bytes, *offset);
    let mut cursor = ByteCursor::new(bytes, *offset);
    let value = cursor.float_in(limit)?;
    *offset = cursor.offset;
    Some(value)
}

#[inline(always)]
fn parse_f32(bytes: &[u8], offset: &mut usize) -> Option<f32> {
    if let Some(value) = parse_f32_fast(bytes, offset) {
        return Some(value);
    }
    parse_f32_slow(bytes, offset)
}

#[inline(always)]
fn vector(bytes: &[u8], offset: &mut usize) -> Option<Vec3> {
    let x = parse_f32(bytes, offset)?;
    let y = parse_f32(bytes, offset)?;
    let z = parse_f32(bytes, offset)?;
    Some([x, y, z])
}

#[inline(always)]
fn is_delim_or_end(bytes: &[u8], at: usize) -> bool {
    at >= bytes.len() || is_space(bytes[at])
}

#[inline(always)]
fn starts_word_5(bytes: &[u8], at: usize, target: [u8; 5]) -> bool {
    at + 5 <= bytes.len()
        && bytes[at] | 32 == target[0]
        && bytes[at + 1] | 32 == target[1]
        && bytes[at + 2] | 32 == target[2]
        && bytes[at + 3] | 32 == target[3]
        && bytes[at + 4] | 32 == target[4]
        && is_delim_or_end(bytes, at + 5)
}

#[inline(always)]
fn starts_word_6(bytes: &[u8], at: usize, target: [u8; 6]) -> bool {
    at + 6 <= bytes.len()
        && bytes[at] | 32 == target[0]
        && bytes[at + 1] | 32 == target[1]
        && bytes[at + 2] | 32 == target[2]
        && bytes[at + 3] | 32 == target[3]
        && bytes[at + 4] | 32 == target[4]
        && bytes[at + 5] | 32 == target[5]
        && is_delim_or_end(bytes, at + 6)
}

#[inline(always)]
fn starts_word_8(bytes: &[u8], at: usize, target_key: u64) -> bool {
    at + 8 <= bytes.len()
        && u64::from_be_bytes([
            bytes[at],
            bytes[at + 1],
            bytes[at + 2],
            bytes[at + 3],
            bytes[at + 4],
            bytes[at + 5],
            bytes[at + 6],
            bytes[at + 7],
        ]) | SMALL_LETTERS
            == target_key
        && is_delim_or_end(bytes, at + 8)
}

const FACET_KEY: u64 = key(b"facet") | SMALL_LETTERS;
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

fn parse_chunk(bytes: &[u8], range: Range<usize>, cap: usize) -> Chunk {
    let slice = &bytes[range.start..range.end.min(bytes.len())];
    let end = slice.len();
    let reserve = (end / 160 + 1).min(cap);
    let mut chunk = Chunk {
        positions: Vec::with_capacity(reserve * 9),
        normals: Vec::with_capacity(reserve * 9),
        triangles: 0,
        finite: true,
        limit_hit: false,
        error: None,
    };
    let mut largest = 0u32;
    let mut normal = [0.0f32; 3];
    let mut triangle = [[0.0f32; 3]; 3];
    let mut filled = 0;
    let mut pos = 0;
    while pos < end {
        while pos < end && is_line_space(slice[pos]) {
            pos += 1;
        }
        if pos >= end {
            break;
        }
        let b = slice[pos];
        if b == 10 || b == 13 {
            pos = next_line(slice, pos);
            continue;
        }
        let first = b | 32;
        if first == b'v' && starts_word_6(slice, pos, *b"vertex") {
            pos += 6;
            let Some(point) = vector(slice, &mut pos) else {
                chunk.error = Some(Error::Malformed);
                break;
            };
            if filled >= 3 {
                chunk.error = Some(Error::Malformed);
                break;
            }
            triangle[filled] = point;
            filled += 1;
        } else if first == b'f' && starts_word_5(slice, pos, *b"facet") {
            pos += 5;
            while pos < end && is_line_space(slice[pos]) {
                pos += 1;
            }
            while pos < end && !is_space(slice[pos]) {
                pos += 1;
            }
            normal = vector(slice, &mut pos).unwrap_or([0.0; 3]);
            filled = 0;
        } else if first == b'e' && starts_word_8(slice, pos, END_KEY) {
            pos += 8;
            if filled != 3 {
                chunk.error = Some(Error::Malformed);
                break;
            }
            if chunk.triangles >= cap {
                chunk.limit_hit = true;
                break;
            }
            let a = identity_vec3(triangle[0]);
            let b = identity_vec3(triangle[1]);
            let c = identity_vec3(triangle[2]);
            largest = magnitude_max(largest, a);
            largest = magnitude_max(largest, b);
            largest = magnitude_max(largest, c);
            chunk.positions.extend_from_slice(&[a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2]]);
            let n = facet_normal(normal, triangle[0], triangle[1], triangle[2]);
            chunk.normals.extend_from_slice(&[n[0], n[1], n[2], n[0], n[1], n[2], n[0], n[1], n[2]]);
            chunk.triangles += 1;
            filled = 0;
        }
        pos = next_line(slice, line_end(slice, pos));
    }
    chunk.finite = largest < INFINITY_BITS;
    chunk
}

fn read_ascii(bytes: &[u8], assembly: &Assembly, threads: usize) -> Result<Mesh, Error> {
    let limits = assembly.limits();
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
                let range = pair[0]..pair[1];
                share(scope, move || *slot = Some(parse_chunk(bytes, range, cap)));
            }
        });
        chunks.into_iter().flatten().collect()
    } else {
        vec![parse_chunk(bytes, 0..bytes.len(), cap)]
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
