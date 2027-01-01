use crate::assembly::Assembly;
use crate::color;
use crate::crease;
use crate::cursor::{ByteCursor, key};
use crate::error::Error;
use crate::math::{IDENTITY, Vec3};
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
    if !first.is_empty() && bytes[first.end - 1] == b'\\' {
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

fn more_positions(cursor: &mut ByteCursor, source: &mut MeshSource, limit: usize, threads: usize) {
    const BATCH: usize = 1 << 16;
    if threads == 1 {
        return;
    }
    let bytes = cursor.bytes;
    let mut lines = Vec::new();
    let remaining = (limit - source.vertex_count()).min(BATCH);
    while lines.len() < remaining && bytes[cursor.offset..].starts_with(b"v ") {
        let mut comment = None;
        let Some(line) = cursor.line_with_comment(&mut comment) else { break };
        if bytes[line.end - 1] == b'\\' {
            cursor.offset = line.start;
            break;
        }
        lines.push(line.start + 2..comment.unwrap_or(line.end));
    }
    let count = parts(threads, lines.len(), 4096);
    if count == 1 || lines.len() < 256 {
        for line in lines {
            append(3, &mut ByteCursor::within(bytes, line), &mut source.positions);
        }
        return;
    }
    let start = source.positions.len();
    source.positions.resize(start + lines.len() * 3, 0.0);
    let per = lines.len().div_ceil(count);
    std::thread::scope(|scope| {
        for (lines, values) in lines.chunks(per).zip(source.positions[start..].chunks_mut(per * 3)) {
            share(scope, move || {
                for (line, point) in lines.iter().zip(values.as_chunks_mut::<3>().0) {
                    let mut words = ByteCursor::within(bytes, line.clone());
                    for value in point {
                        *value = words.float_in(words.end).unwrap_or(0.0);
                    }
                }
            });
        }
    });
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
                more_positions(&mut cursor, &mut source, limits.max_vertices, assembly.threads());
            }
            NORMAL => {
                if source.normals.len() / 3 >= corner_limit {
                    return Err(Error::TooComplex);
                }
                append(3, &mut words, &mut source.normals);
            }
            TEXCOORD => {
                if source.texcoords.len() / 2 >= corner_limit {
                    return Err(Error::TooComplex);
                }
                append(2, &mut words, &mut source.texcoords);
            }
            POLYGON => {
                face.clear();
                while let Some(word) = words.word() {
                    if face.len() >= corner_limit {
                        return Err(Error::TooComplex);
                    }
                    face.push(corner(word, &words, &source).ok_or(Error::Malformed)?);
                }
                if face.len() < 3 {
                    continue;
                }
                corner_count += (face.len() - 2) * 3;
                if corner_count > corner_limit {
                    return Err(Error::TooComplex);
                }
                let target = &mut groups[group].corners;
                if face.len() == 3 {
                    target.extend_from_slice(&face);
                    continue;
                }
                points.clear();
                for corner in &face {
                    let index = corner.position as usize;
                    points.push(if index < source.vertex_count() {
                        [source.positions[index * 3], source.positions[index * 3 + 1], source.positions[index * 3 + 2]]
                    } else {
                        [0.0; 3]
                    });
                }
                polygon::triangles(&points, |a, b, c| {
                    target.push(face[a]);
                    target.push(face[b]);
                    target.push(face[c]);
                });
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
