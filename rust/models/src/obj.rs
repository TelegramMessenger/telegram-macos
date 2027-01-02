use crate::assembly::Assembly;
use crate::color;
use crate::crease;
use crate::cursor::{BYTE_ORDER_MARK, ByteCursor, key};
use crate::error::Error;
use crate::math::{IDENTITY, Vec3};
use crate::numbers::{decimal, is_space};
use crate::parallel::{parts, share};
use crate::payload::{Lighting, Material};
use crate::polygon;
use crate::source::{ABSENT, Corner, MeshSource};
use std::collections::HashMap;
use std::ops::Range;

const MAX_MATERIAL_FILE_BYTES: usize = 1 << 20;
const MAX_LIBRARIES: usize = 16;
const MAX_GROUPS: usize = 16_384;

const VERTEX: u64 = key(b"v");
const NORMAL: u64 = key(b"vn");
const TEXCOORD: u64 = key(b"vt");
const POLYGON: u64 = key(b"f");
const USE_MATERIAL: u64 = key(b"usemtl");
const LIBRARY: u64 = key(b"mtllib");

struct Definition {
    color: [f32; 3],
    opacity: f32,
    texture: Option<String>,
    roughness: f32,
}

impl Definition {
    fn new() -> Definition {
        Definition { color: [1.0; 3], opacity: 1.0, texture: None, roughness: 0.9 }
    }
}

enum Logical {
    Borrowed(Range<usize>),
    Joined,
}

fn logical_line(cursor: &mut ByteCursor, joined: &mut Vec<u8>) -> Option<Logical> {
    let bytes = cursor.bytes;
    let mut comment = None;
    let first = cursor.line_with_comment(&mut comment)?;
    if comment.is_none() && !first.is_empty() && bytes[first.end - 1] == b'\\' {
        joined.clear();
        joined.extend_from_slice(&bytes[first]);
        while joined.last() == Some(&b'\\')
            && let Some(next) = cursor.line()
        {
            let last = joined.len() - 1;
            joined[last] = 32;
            joined.extend_from_slice(&bytes[next]);
        }
        if let Some(mark) = joined.iter().position(|byte| *byte == b'#') {
            joined.truncate(mark);
        }
        return Some(Logical::Joined);
    }
    Some(Logical::Borrowed(first.start..comment.unwrap_or(first.end)))
}

fn is_blank(character: char) -> bool {
    matches!(
        character,
        '\t' | ' ' | '\u{a0}' | '\u{1680}' | '\u{2000}'..='\u{200b}' | '\u{202f}' | '\u{205f}' | '\u{3000}'
    )
}

fn rest(words: &ByteCursor) -> String {
    let end = words.end.max(words.offset);
    String::from_utf8_lossy(&words.bytes[words.offset.min(end)..end]).trim_matches(is_blank).to_owned()
}

fn append(count: usize, words: &mut ByteCursor, values: &mut Vec<f32>) {
    for _ in 0..count {
        let end = words.end;
        values.push(words.float_in(end).unwrap_or(0.0));
    }
}

#[inline(always)]
fn byte_mask(word: u64, byte: u8) -> u64 {
    let pattern = word ^ (u64::from(byte) * 0x0101_0101_0101_0101);
    pattern.wrapping_sub(0x0101_0101_0101_0101) & !pattern & 0x8080_8080_8080_8080
}

#[inline(always)]
fn skip_eol(bytes: &[u8], mut index: usize) -> usize {
    if index < bytes.len() && bytes[index] == 13 {
        index += 1;
    }
    if index < bytes.len() && bytes[index] == 10 {
        index += 1;
    }
    index
}

#[inline(always)]
fn find_eol(bytes: &[u8], mut index: usize) -> usize {
    let end = bytes.len();
    while index + 8 <= end {
        let mut raw = [0u8; 8];
        raw.copy_from_slice(&bytes[index..index + 8]);
        let word = u64::from_le_bytes(raw);
        let hit = byte_mask(word, 10) | byte_mask(word, 13);
        if hit != 0 {
            return index + (hit.trailing_zeros() / 8) as usize;
        }
        index += 8;
    }
    while index < end {
        let byte = bytes[index];
        if byte == 10 || byte == 13 {
            return index;
        }
        index += 1;
    }
    end
}

#[inline(always)]
fn find_plain_line(bytes: &[u8], start: usize, mut index: usize) -> Option<(usize, usize)> {
    let end = bytes.len();
    while index + 8 <= end {
        let mut raw = [0u8; 8];
        raw.copy_from_slice(&bytes[index..index + 8]);
        let word = u64::from_le_bytes(raw);
        let hit = byte_mask(word, 10) | byte_mask(word, 13) | byte_mask(word, 35);
        if hit != 0 {
            let pos = index + (hit.trailing_zeros() / 8) as usize;
            let byte = bytes[pos];
            if byte == 35 || (pos > start && bytes[pos - 1] == b'\\') {
                return None;
            }
            return Some((pos, skip_eol(bytes, pos)));
        }
        index += 8;
    }
    while index < end {
        let byte = bytes[index];
        if byte == 35 {
            return None;
        }
        if byte == 10 || byte == 13 {
            if index > start && bytes[index - 1] == b'\\' {
                return None;
            }
            return Some((index, skip_eol(bytes, index)));
        }
        index += 1;
    }
    if end > start && bytes[end - 1] == b'\\' {
        return None;
    }
    Some((end, end))
}

fn is_line_start(bytes: &[u8], at: usize) -> bool {
    at == 0 || bytes[at - 1] == 10 || (bytes[at - 1] == 13 && bytes.get(at) != Some(&10))
}

fn scan_plain_run(bytes: &[u8], start: usize, prefix: &[u8], limit: usize) -> (usize, usize) {
    let mut at = start;
    let mut lines = 0usize;
    let prefix_len = prefix.len();
    while lines < limit && bytes[at..].starts_with(prefix) {
        let Some((_, next)) = find_plain_line(bytes, at, at + prefix_len) else {
            break;
        };
        at = next;
        lines += 1;
    }
    (at, lines)
}

fn split_lines(bytes: &[u8], start: usize, end: usize, count: usize) -> Vec<usize> {
    let mut bounds = Vec::with_capacity(count + 1);
    bounds.push(start);
    let len = end - start;
    for part in 1..count {
        let prev = *bounds.last().unwrap_or(&start);
        let rough = start + len * part / count;
        let split = if rough > prev && is_line_start(bytes, rough) {
            rough
        } else {
            skip_eol(bytes, find_eol(bytes, rough.max(prev))).min(end)
        };
        if split > prev && split < end {
            bounds.push(split);
        }
    }
    bounds.push(end);
    bounds
}

#[inline(always)]
fn is_h_space(byte: u8) -> bool {
    byte == 32 || byte == 9 || byte == 11 || byte == 12
}

#[inline(always)]
fn parse_vector_line<const N: usize>(bytes: &[u8], start: usize, end: usize, out: &mut Vec<f32>) -> usize {
    let mut at = start;
    let mut parsed = [0.0f32; N];
    for slot in &mut parsed {
        while at < end && is_h_space(bytes[at]) {
            at += 1;
        }
        if at >= end || bytes[at] == 10 || bytes[at] == 13 {
            out.extend_from_slice(&parsed);
            return skip_eol(bytes, at).min(end);
        }
        let saved = at;
        if let Some(value) = decimal(bytes, &mut at, end)
            && value.to_bits() & 0x1fff_ffff != 0x1000_0000
            && (value == 0.0 || value.abs() >= 1e-30)
        {
            *slot = value as f32;
        } else {
            let eol = find_eol(bytes, saved).min(end);
            let mut full = ByteCursor::within(bytes, start..eol);
            append(N, &mut full, out);
            return skip_eol(bytes, eol).min(end);
        }
    }
    out.extend_from_slice(&parsed);
    while at < end && is_h_space(bytes[at]) {
        at += 1;
    }
    if at >= end || bytes[at] == 10 || bytes[at] == 13 {
        return skip_eol(bytes, at).min(end);
    }
    skip_eol(bytes, find_eol(bytes, at).min(end)).min(end)
}

fn parse_vector_range<const N: usize>(
    bytes: &[u8],
    start: usize,
    end: usize,
    prefix_len: usize,
    out: &mut Vec<f32>,
) {
    let mut at = start;
    while at < end {
        at = parse_vector_line::<N>(bytes, at + prefix_len, end, out);
    }
}

fn more_vectors<const N: usize>(
    cursor: &mut ByteCursor,
    prefix: &[u8],
    values: &mut Vec<f32>,
    limit: usize,
    threads: usize,
) {
    let bytes = cursor.bytes;
    let start = cursor.offset;
    let remaining = limit.saturating_sub(values.len() / N);
    if remaining == 0 || !bytes[start..].starts_with(prefix) {
        return;
    }
    let prefix_len = prefix.len();
    if threads == 1 {
        let mut at = start;
        let mut done = 0usize;
        let end = bytes.len();
        while done < remaining && bytes[at..].starts_with(prefix) {
            let saved_len = values.len();
            let mut pos = at + prefix_len;
            let mut ok = true;
            let mut parsed = [0.0f32; N];
            for slot in &mut parsed {
                while pos < end && is_h_space(bytes[pos]) {
                    pos += 1;
                }
                if pos >= end || bytes[pos] == 10 || bytes[pos] == 13 {
                    if pos > at && bytes[pos - 1] == b'\\' {
                        ok = false;
                    }
                    break;
                }
                if let Some(value) = decimal(bytes, &mut pos, end)
                    && value.to_bits() & 0x1fff_ffff != 0x1000_0000
                    && (value == 0.0 || value.abs() >= 1e-30)
                {
                    *slot = value as f32;
                } else {
                    ok = false;
                    break;
                }
            }
            if ok {
                while pos < end && is_h_space(bytes[pos]) {
                    pos += 1;
                }
                if (pos >= end || bytes[pos] == 10 || bytes[pos] == 13) && !(pos > at && bytes[pos - 1] == b'\\') {
                    values.extend_from_slice(&parsed);
                    at = skip_eol(bytes, pos);
                    done += 1;
                    continue;
                }
            }
            values.truncate(saved_len);
            let Some((eol, next)) = find_plain_line(bytes, at, at + prefix_len) else {
                break;
            };
            parse_vector_line::<N>(bytes, at + prefix_len, eol, values);
            at = next;
            done += 1;
        }
        cursor.offset = at;
        return;
    }
    let (end, lines) = scan_plain_run(bytes, start, prefix, remaining);
    cursor.offset = end;
    let count = parts(threads, lines, 8192);
    if count <= 1 {
        values.reserve(lines * N);
        parse_vector_range::<N>(bytes, start, end, prefix_len, values);
        return;
    }
    let bounds = split_lines(bytes, start, end, count);
    if bounds.len() <= 2 {
        values.reserve(lines * N);
        parse_vector_range::<N>(bytes, start, end, prefix_len, values);
        return;
    }
    let mut chunks: Vec<Vec<f32>> = Vec::new();
    chunks.resize_with(bounds.len() - 1, Vec::new);
    std::thread::scope(|scope| {
        let (first, rest) = chunks.split_first_mut().unwrap();
        for (slot, pair) in rest.iter_mut().zip(bounds[1..].windows(2)) {
            let (chunk_start, chunk_end) = (pair[0], pair[1]);
            share(scope, move || {
                let mut out = Vec::with_capacity(((chunk_end - chunk_start) / 20 + 1) * N);
                parse_vector_range::<N>(bytes, chunk_start, chunk_end, prefix_len, &mut out);
                *slot = out;
            });
        }
        first.reserve(((bounds[1] - bounds[0]) / 20 + 1) * N);
        parse_vector_range::<N>(bytes, bounds[0], bounds[1], prefix_len, first);
    });
    let total: usize = chunks.iter().map(Vec::len).sum();
    values.reserve(total);
    for chunk in chunks {
        values.extend_from_slice(&chunk);
    }
}

struct FaceChunk {
    corners: Vec<Corner>,
    added: usize,
    error: Option<Error>,
}

fn parse_face_words(
    words: &mut ByteCursor,
    source: &MeshSource,
    corner_limit: usize,
    remaining: usize,
    out: &mut Vec<Corner>,
    face: &mut Vec<Corner>,
    points: &mut Vec<Vec3>,
) -> Result<usize, Error> {
    if corner_limit >= 3
        && let Some(w0) = words.word()
    {
        let c0 = corner(w0, words, source).ok_or(Error::Malformed)?;
        let Some(w1) = words.word() else { return Ok(0) };
        let c1 = corner(w1, words, source).ok_or(Error::Malformed)?;
        let Some(w2) = words.word() else { return Ok(0) };
        let c2 = corner(w2, words, source).ok_or(Error::Malformed)?;
        if let Some(w3) = words.word() {
            if corner_limit == 3 {
                return Err(Error::TooComplex);
            }
            face.clear();
            face.push(c0);
            face.push(c1);
            face.push(c2);
            face.push(corner(w3, words, source).ok_or(Error::Malformed)?);
            while let Some(word) = words.word() {
                if face.len() >= corner_limit {
                    return Err(Error::TooComplex);
                }
                face.push(corner(word, words, source).ok_or(Error::Malformed)?);
            }
            let tri_corners = (face.len() - 2) * 3;
            if tri_corners > remaining {
                return Err(Error::TooComplex);
            }
            points.clear();
            for c in face.iter() {
                let index = c.position as usize;
                points.push(if index < source.vertex_count() {
                    [
                        source.positions[index * 3],
                        source.positions[index * 3 + 1],
                        source.positions[index * 3 + 2],
                    ]
                } else {
                    [0.0; 3]
                });
            }
            polygon::triangles(points, |a, b, c| {
                out.push(face[a]);
                out.push(face[b]);
                out.push(face[c]);
            });
            return Ok(tri_corners);
        }
        if 3 > remaining {
            return Err(Error::TooComplex);
        }
        out.extend_from_slice(&[c0, c1, c2]);
        return Ok(3);
    }
    if corner_limit < 3 && words.word().is_some() {
        return Err(Error::TooComplex);
    }
    Ok(0)
}

#[inline(always)]
fn run_in(bytes: &[u8], at: &mut usize, end: usize) -> Option<(u32, usize)> {
    let start = *at;
    let mut value = 0u32;
    while *at < end {
        let digit = bytes[*at].wrapping_sub(b'0');
        if digit >= 10 {
            break;
        }
        if *at - start == 9 {
            return None;
        }
        value = value * 10 + u32::from(digit);
        *at += 1;
    }
    Some((value, *at - start))
}

#[inline(always)]
fn quick_corner_step(bytes: &[u8], at: &mut usize, end: usize) -> Option<Option<Corner>> {
    let mut index = *at;
    let (position, length) = run_in(bytes, &mut index, end)?;
    if length == 0 {
        return None;
    }
    let (mut texcoord, mut normal) = (ABSENT, ABSENT);
    if index < end && bytes[index] == b'/' {
        index += 1;
        let (value, length) = run_in(bytes, &mut index, end)?;
        if length > 0 && value != 0 {
            texcoord = value - 1;
        }
        if index < end && bytes[index] == b'/' {
            index += 1;
            let (value, length) = run_in(bytes, &mut index, end)?;
            if length > 0 && value != 0 {
                normal = value - 1;
            }
        }
    }
    if index < end && !is_space(bytes[index]) {
        return None;
    }
    *at = index;
    Some((position != 0).then(|| Corner { position: position - 1, normal, texcoord }))
}

#[allow(clippy::too_many_arguments)]
fn parse_face_range(
    bytes: &[u8],
    start: usize,
    end: usize,
    source: &MeshSource,
    corner_limit: usize,
    mut remaining: usize,
    out: &mut Vec<Corner>,
    face: &mut Vec<Corner>,
    points: &mut Vec<Vec3>,
) -> Result<usize, Error> {
    let mut at = start;
    let mut total = 0usize;
    while at < end {
        let mut pos = at + 2;
        if corner_limit >= 3 {
            let mut tri = [Corner { position: 0, normal: ABSENT, texcoord: ABSENT }; 3];
            let mut fast = true;
            for slot in &mut tri {
                while pos < end && is_h_space(bytes[pos]) {
                    pos += 1;
                }
                match quick_corner_step(bytes, &mut pos, end) {
                    Some(Some(c)) => *slot = c,
                    _ => {
                        fast = false;
                        break;
                    }
                }
            }
            if fast {
                while pos < end && is_h_space(bytes[pos]) {
                    pos += 1;
                }
                if pos >= end || bytes[pos] == 10 || bytes[pos] == 13 {
                    if 3 > remaining {
                        return Err(Error::TooComplex);
                    }
                    out.extend_from_slice(&tri);
                    total += 3;
                    remaining -= 3;
                    at = skip_eol(bytes, pos).min(end);
                    continue;
                }
            }
        }
        let eol = find_eol(bytes, at + 2).min(end);
        let mut words = ByteCursor::within(bytes, at + 2..eol);
        let added = parse_face_words(&mut words, source, corner_limit, remaining, out, face, points)?;
        total += added;
        remaining -= added;
        at = skip_eol(bytes, eol).min(end);
    }
    Ok(total)
}

#[allow(clippy::too_many_arguments)]
fn more_faces(
    cursor: &mut ByteCursor,
    source: &MeshSource,
    corner_limit: usize,
    corner_count: &mut usize,
    target: &mut Vec<Corner>,
    threads: usize,
    face: &mut Vec<Corner>,
    points: &mut Vec<Vec3>,
) -> Result<(), Error> {
    let bytes = cursor.bytes;
    let start = cursor.offset;
    if !bytes[start..].starts_with(b"f ") {
        return Ok(());
    }
    if threads == 1 {
        let mut at = start;
        let mut remaining = corner_limit.saturating_sub(*corner_count);
        while bytes[at..].starts_with(b"f ") {
            let Some((eol, next)) = find_plain_line(bytes, at, at + 2) else {
                break;
            };
            let mut words = ByteCursor::within(bytes, at + 2..eol);
            let added = parse_face_words(&mut words, source, corner_limit, remaining, target, face, points)?;
            *corner_count += added;
            remaining -= added;
            at = next;
        }
        cursor.offset = at;
        return Ok(());
    }
    let (end, lines) = scan_plain_run(bytes, start, b"f ", corner_limit.max(1));
    cursor.offset = end;
    let count = parts(threads, lines, 4096);
    let bounds = if count > 1 { split_lines(bytes, start, end, count) } else { Vec::new() };
    if bounds.len() <= 2 {
        let remaining = corner_limit.saturating_sub(*corner_count);
        let added = parse_face_range(bytes, start, end, source, corner_limit, remaining, target, face, points)?;
        *corner_count += added;
        return Ok(());
    }
    let remaining_limit = corner_limit.saturating_sub(*corner_count);
    let run_chunk = |chunk_start: usize, chunk_end: usize| -> FaceChunk {
        let mut corners = Vec::with_capacity(((chunk_end - chunk_start) / 24 + 1) * 3);
        let mut local_face = Vec::new();
        let mut local_points = Vec::new();
        match parse_face_range(
            bytes,
            chunk_start,
            chunk_end,
            source,
            corner_limit,
            remaining_limit,
            &mut corners,
            &mut local_face,
            &mut local_points,
        ) {
            Ok(added) => FaceChunk { corners, added, error: None },
            Err(error) => FaceChunk { corners, added: 0, error: Some(error) },
        }
    };
    let mut chunks: Vec<FaceChunk> = Vec::new();
    chunks.resize_with(bounds.len() - 1, || FaceChunk { corners: Vec::new(), added: 0, error: None });
    std::thread::scope(|scope| {
        let (first, rest) = chunks.split_first_mut().unwrap();
        for (slot, pair) in rest.iter_mut().zip(bounds[1..].windows(2)) {
            let (chunk_start, chunk_end) = (pair[0], pair[1]);
            share(scope, move || *slot = run_chunk(chunk_start, chunk_end));
        }
        *first = run_chunk(bounds[0], bounds[1]);
    });
    let mut total_corners = 0usize;
    for (chunk, pair) in chunks.iter().zip(bounds.windows(2)) {
        let remaining = corner_limit.saturating_sub(*corner_count + total_corners);
        if chunk.error.is_some() {
            let mut scratch = Vec::new();
            parse_face_range(bytes, pair[0], pair[1], source, corner_limit, remaining, &mut scratch, face, points)?;
        }
        if chunk.added > remaining {
            return Err(Error::TooComplex);
        }
        total_corners += chunk.added;
    }
    target.reserve(total_corners);
    for chunk in chunks {
        target.extend_from_slice(&chunk.corners);
    }
    *corner_count += total_corners;
    Ok(())
}

fn index_of(words: &ByteCursor, part: Range<usize>, count: usize) -> Option<u32> {
    if part.is_empty() {
        return None;
    }
    let value = words.integer(part)?;
    let resolved = if value < 0 { count as i64 + value } else { value - 1 };
    if value != 0 && resolved >= 0 { u32::try_from(resolved).ok() } else { None }
}

fn run(bytes: &[u8], at: &mut usize) -> Option<(u32, usize)> {
    let start = *at;
    let mut value = 0u32;
    while let Some(digit) = bytes.get(*at).map(|byte| byte.wrapping_sub(b'0')).filter(|digit| *digit < 10) {
        if *at - start == 9 {
            return None;
        }
        value = value * 10 + u32::from(digit);
        *at += 1;
    }
    Some((value, *at - start))
}

fn quick_corner(bytes: &[u8]) -> Option<Option<Corner>> {
    let mut at = 0;
    let (position, length) = run(bytes, &mut at)?;
    if length == 0 {
        return None;
    }
    let (mut texcoord, mut normal) = (ABSENT, ABSENT);
    if at < bytes.len() {
        if bytes[at] != b'/' {
            return None;
        }
        at += 1;
        let (value, length) = run(bytes, &mut at)?;
        if length > 0 && value != 0 {
            texcoord = value - 1;
        }
        if at < bytes.len() {
            if bytes[at] != b'/' {
                return None;
            }
            at += 1;
            let (value, length) = run(bytes, &mut at)?;
            if length > 0 && value != 0 {
                normal = value - 1;
            }
            if at < bytes.len() {
                return None;
            }
        }
    }
    Some((position != 0).then(|| Corner { position: position - 1, normal, texcoord }))
}

fn corner(word: Range<usize>, words: &ByteCursor, source: &MeshSource) -> Option<Corner> {
    let bytes = &words.bytes[word.clone()];
    if let Some(done) = quick_corner(bytes) {
        return done;
    }
    let first = word.start + bytes.iter().position(|byte| *byte == b'/').unwrap_or(bytes.len());
    let middle = (first + 1).min(word.end)..word.end;
    let second =
        middle.start + words.bytes[middle.clone()].iter().position(|byte| *byte == b'/').unwrap_or(middle.len());
    let second = if second >= middle.end { word.end } else { second };
    let position = index_of(words, word.start..first, source.vertex_count())?;
    let normal = index_of(words, (second + 1).min(word.end)..word.end, source.normals.len() / 3).unwrap_or(ABSENT);
    let texcoord = index_of(words, middle.start..second, source.texcoords.len() / 2).unwrap_or(ABSENT);
    Some(Corner { position, normal, texcoord })
}

fn definitions(bytes: &[u8], limit: usize, into: &mut HashMap<String, Definition>) {
    let bytes = bytes.strip_prefix(BYTE_ORDER_MARK).unwrap_or(bytes);
    let mut cursor = ByteCursor::new(bytes, 0);
    let mut joined = Vec::new();
    let mut name: Option<String> = None;
    while let Some(line) = logical_line(&mut cursor, &mut joined) {
        let mut words = match line {
            Logical::Borrowed(range) => ByteCursor::within(bytes, range),
            Logical::Joined => ByteCursor::new(&joined, 0),
        };
        let Some(keyword) = words.word() else {
            continue;
        };
        let keyword = &words.bytes[keyword];
        if keyword == b"newmtl" {
            let candidate = rest(&words);
            if into.len() >= limit {
                name = None;
            } else {
                into.insert(candidate.clone(), Definition::new());
                name = Some(candidate);
            }
            continue;
        }
        let Some(definition) = name.as_ref().and_then(|name| into.get_mut(name)) else {
            continue;
        };
        let end = words.end;
        match keyword {
            b"Kd" => {
                if let Some(red) = words.float_in(end) {
                    let green = words.float_in(end).unwrap_or(red);
                    let blue = words.float_in(end).unwrap_or(red);
                    definition.color = [color::clamped(red), color::clamped(green), color::clamped(blue)];
                }
            }
            b"d" => {
                if let Some(value) = words.float_in(end) {
                    definition.opacity = color::clamped(value);
                }
            }
            b"map_Kd" => {
                let mut path = None;
                while let Some(word) = words.word() {
                    path = Some(String::from_utf8_lossy(&words.bytes[word]).into_owned());
                }
                definition.texture = path;
            }
            b"roughness" => {
                if let Some(value) = words.float_in(end)
                    && words.float_in(end).is_some()
                    && words.float_in(end).is_some()
                {
                    definition.roughness = color::clamped(value);
                }
            }
            _ => {}
        }
    }
}

struct Group {
    name: Option<String>,
    corners: Vec<Corner>,
}

pub fn read(bytes: &[u8], assembly: &mut Assembly) -> Result<(), Error> {
    let bytes = bytes.strip_prefix(BYTE_ORDER_MARK).unwrap_or(bytes);
    let limits = *assembly.limits();
    let resources = assembly.resources();
    let mut cursor = ByteCursor::new(bytes, 0);
    let mut source = MeshSource::default();
    let mut materials: HashMap<String, Definition> = HashMap::new();
    let mut libraries = 0;
    let mut groups = vec![Group { name: None, corners: Vec::new() }];
    let mut group_indices: HashMap<String, usize> = HashMap::new();
    let mut group = 0;
    let mut corner_count = 0usize;
    let mut face: Vec<Corner> = Vec::new();
    let mut points: Vec<Vec3> = Vec::new();
    let mut joined = Vec::new();
    let corner_limit = limits.max_triangles * 3;

    while let Some(line) = logical_line(&mut cursor, &mut joined) {
        let mut words = match line {
            Logical::Borrowed(range) => ByteCursor::within(bytes, range),
            Logical::Joined => ByteCursor::new(&joined, 0),
        };
        let Some(keyword) = words.word().map(|word| words.key_of(word)) else {
            continue;
        };
        match keyword {
            VERTEX => {
                if source.vertex_count() >= limits.max_vertices {
                    return Err(Error::TooComplex);
                }
                append(3, &mut words, &mut source.positions);
                more_vectors::<3>(&mut cursor, b"v ", &mut source.positions, limits.max_vertices, assembly.threads());
            }
            NORMAL => {
                if source.normals.len() / 3 >= corner_limit {
                    return Err(Error::TooComplex);
                }
                append(3, &mut words, &mut source.normals);
                more_vectors::<3>(&mut cursor, b"vn ", &mut source.normals, corner_limit, assembly.threads());
            }
            TEXCOORD => {
                if source.texcoords.len() / 2 >= corner_limit {
                    return Err(Error::TooComplex);
                }
                append(2, &mut words, &mut source.texcoords);
                more_vectors::<2>(&mut cursor, b"vt ", &mut source.texcoords, corner_limit, assembly.threads());
            }
            POLYGON => {
                let remaining = corner_limit.saturating_sub(corner_count);
                corner_count += parse_face_words(
                    &mut words,
                    &source,
                    corner_limit,
                    remaining,
                    &mut groups[group].corners,
                    &mut face,
                    &mut points,
                )?;
                more_faces(
                    &mut cursor,
                    &source,
                    corner_limit,
                    &mut corner_count,
                    &mut groups[group].corners,
                    assembly.threads(),
                    &mut face,
                    &mut points,
                )?;
            }
            USE_MATERIAL => {
                let name = rest(&words);
                if let Some(existing) = group_indices.get(&name) {
                    group = *existing;
                } else {
                    if groups.len() >= MAX_GROUPS {
                        return Err(Error::TooComplex);
                    }
                    group = groups.len();
                    group_indices.insert(name.clone(), group);
                    groups.push(Group { name: Some(name), corners: Vec::new() });
                }
            }
            LIBRARY => {
                libraries += 1;
                if libraries > MAX_LIBRARIES {
                    continue;
                }
                if let Some(data) = resources.file(&rest(&words), MAX_MATERIAL_FILE_BYTES)
                    && data.len() <= MAX_MATERIAL_FILE_BYTES
                {
                    definitions(&data, limits.max_materials, &mut materials);
                }
            }
            _ => {}
        }
    }

    fill_missing_texcoords(&mut source, &mut groups);
    for value in source.texcoords.iter_mut().skip(1).step_by(2) {
        *value = 1.0 - *value;
    }
    if groups.len() == 1
        && !groups[0].corners.is_empty()
        && source.normals.is_empty()
        && groups[0].corners.iter().all(|corner| corner.normal == ABSENT)
    {
        source.normals = crease::generate(&source.positions, &mut groups[0].corners, false, assembly.threads());
        source.normals_unique = true;
    } else if groups.iter().any(|group| group.corners.iter().any(|corner| corner.normal == ABSENT)) {
        let mut corners: Vec<Corner> = groups.iter().flat_map(|group| group.corners.iter().copied()).collect();
        let offset = u32::try_from(source.normals.len() / 3).unwrap_or(u32::MAX);
        let in_order = corners.iter().any(|corner| corner.normal != ABSENT && corner.normal >= offset);
        let generated = crease::generate(&source.positions, &mut corners, in_order, assembly.threads());
        source.normals_unique = source.normals.is_empty();
        let mut start = 0;
        for group in &mut groups {
            for corner in &mut group.corners {
                if corner.normal == ABSENT && corners[start].normal != ABSENT {
                    corner.normal = offset.wrapping_add(corners[start].normal);
                }
                start += 1;
            }
        }
        source.normals.extend_from_slice(&generated);
    }

    for group in groups.iter().filter(|group| !group.corners.is_empty()) {
        let material =
            match group.name.as_ref().and_then(|name| materials.get(name).map(|definition| (name, definition))) {
                Some((name, definition)) => assembly.material(&format!("m{name}"), |assembly| {
                    let mut texture = -1;
                    if let Some(path) = &definition.texture {
                        let maximum = usize::try_from(limits.max_file_size).unwrap_or(usize::MAX);
                        texture = assembly.texture(path, || resources.file(path, maximum));
                    }
                    let rgb = if texture >= 0 { [1.0; 3] } else { color::from_gamma24(definition.color) };
                    Ok(Material {
                        color: [rgb[0], rgb[1], rgb[2], definition.opacity],
                        metalness: 0.0,
                        roughness: definition.roughness,
                        texture,
                        lighting: Lighting::PhysicallyBased,
                        double_sided: false,
                    })
                })?,
                None => assembly.default_material()?,
            };
        assembly.add(&source, &group.corners, &IDENTITY, material)?;
    }
    Ok(())
}

fn fill_missing_texcoords(source: &mut MeshSource, groups: &mut [Group]) {
    let count = source.texcoords.len() / 2;
    if count == 0 || !groups.iter().any(|group| group.corners.iter().any(|corner| corner.texcoord == ABSENT)) {
        return;
    }
    let filler = u32::try_from(count).unwrap_or(u32::MAX);
    for group in groups {
        for corner in &mut group.corners {
            if corner.texcoord == ABSENT {
                corner.texcoord = filler;
            }
        }
    }
    source.texcoords.extend_from_slice(&[0.0, 0.0]);
}
