use crate::assembly::Assembly;
use crate::crease;
use crate::cursor::ByteCursor;
use crate::error::Error;
use crate::math::{IDENTITY, Vec3};
use crate::numbers::swift_integer;
use crate::parallel::{parts, share};
use crate::polygon;
use crate::source::{ABSENT, Corner, MeshSource};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Scalar {
    Int8,
    Uint8,
    Int16,
    Uint16,
    Int32,
    Uint32,
    Float32,
    Float64,
}

impl Scalar {
    fn width(self) -> usize {
        match self {
            Scalar::Int8 | Scalar::Uint8 => 1,
            Scalar::Int16 | Scalar::Uint16 => 2,
            Scalar::Int32 | Scalar::Uint32 | Scalar::Float32 => 4,
            Scalar::Float64 => 8,
        }
    }

    fn named(name: &[u8]) -> Option<Scalar> {
        Some(match name {
            b"char" | b"int8" => Scalar::Int8,
            b"uchar" | b"uint8" => Scalar::Uint8,
            b"short" | b"int16" => Scalar::Int16,
            b"ushort" | b"uint16" => Scalar::Uint16,
            b"int" | b"int32" => Scalar::Int32,
            b"uint" | b"uint32" => Scalar::Uint32,
            b"float" | b"float32" => Scalar::Float32,
            b"double" | b"float64" => Scalar::Float64,
            _ => return None,
        })
    }
}

struct Property<'a> {
    name: &'a [u8],
    kind: Scalar,
    count_kind: Option<Scalar>,
}

struct Element<'a> {
    name: &'a [u8],
    count: usize,
    properties: Vec<Property<'a>>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Encoding {
    Ascii,
    LittleEndian,
    BigEndian,
}

const MAX_ELEMENTS: usize = 16;
const MAX_PROPERTIES: usize = 64;

fn array<const N: usize>(bytes: &[u8]) -> [u8; N] {
    let mut raw = [0u8; N];
    raw.copy_from_slice(&bytes[..N]);
    raw
}

#[inline(always)]
fn scalar(kind: Scalar, big: bool, bytes: &[u8]) -> f64 {
    match kind {
        Scalar::Uint8 => f64::from(bytes[0]),
        Scalar::Int8 => f64::from(bytes[0] as i8),
        Scalar::Int16 => {
            let raw = array::<2>(bytes);
            f64::from(if big { i16::from_be_bytes(raw) } else { i16::from_le_bytes(raw) })
        }
        Scalar::Uint16 => {
            let raw = array::<2>(bytes);
            f64::from(if big { u16::from_be_bytes(raw) } else { u16::from_le_bytes(raw) })
        }
        Scalar::Int32 => {
            let raw = array::<4>(bytes);
            f64::from(if big { i32::from_be_bytes(raw) } else { i32::from_le_bytes(raw) })
        }
        Scalar::Uint32 => {
            let raw = array::<4>(bytes);
            f64::from(if big { u32::from_be_bytes(raw) } else { u32::from_le_bytes(raw) })
        }
        Scalar::Float32 => {
            let raw = array::<4>(bytes);
            f64::from(if big { f32::from_be_bytes(raw) } else { f32::from_le_bytes(raw) })
        }
        Scalar::Float64 => {
            let raw = array::<8>(bytes);
            if big { f64::from_be_bytes(raw) } else { f64::from_le_bytes(raw) }
        }
    }
}

struct Body<'a> {
    cursor: ByteCursor<'a>,
    encoding: Encoding,
}

impl Body<'_> {
    fn remaining(&self) -> usize {
        self.cursor.end.saturating_sub(self.cursor.offset)
    }

    #[inline(always)]
    fn value(&mut self, kind: Scalar) -> Result<f64, Error> {
        let big = match self.encoding {
            Encoding::Ascii => {
                let end = self.cursor.end;
                return self.cursor.double_in(end).ok_or(Error::Malformed);
            }
            Encoding::LittleEndian => false,
            Encoding::BigEndian => true,
        };
        let start = self.cursor.offset;
        let stop = start + kind.width();
        let bytes = self.cursor.bytes.get(start..stop).filter(|_| stop <= self.cursor.end).ok_or(Error::Malformed)?;
        self.cursor.offset = stop;
        Ok(scalar(kind, big, bytes))
    }

    fn list_count(&mut self, kind: Scalar) -> Result<usize, Error> {
        let value = self.value(kind)?;
        if value >= 0.0 && value <= self.remaining() as f64 && value.fract() == 0.0 {
            Ok(value as usize)
        } else {
            Err(Error::Malformed)
        }
    }

    fn skip(&mut self, property: &Property) -> Result<(), Error> {
        if let Some(count_kind) = property.count_kind {
            for _ in 0..self.list_count(count_kind)? {
                self.value(property.kind)?;
            }
        } else {
            self.value(property.kind)?;
        }
        Ok(())
    }
}

fn header<'a>(cursor: &mut ByteCursor<'a>) -> Result<(Encoding, Vec<Element<'a>>), Error> {
    let bytes = cursor.bytes;
    let mut encoding = None;
    let mut elements: Vec<Element> = Vec::new();
    let mut first = true;
    while let Some(line) = cursor.line() {
        let mut words: [&[u8]; 6] = [&[]; 6];
        let mut count = 0;
        let mut scanner = ByteCursor::new(bytes, line.start);
        while count < 6
            && let Some(word) = scanner.word_in(line.end)
        {
            words[count] = &bytes[word];
            count += 1;
        }
        if first {
            if count != 1 || words[0] != b"ply" {
                return Err(Error::Malformed);
            }
            first = false;
            continue;
        }
        if count == 0 {
            continue;
        }
        match words[0] {
            b"format" if count >= 2 => {
                encoding = Some(match words[1] {
                    b"ascii" => Encoding::Ascii,
                    b"binary_little_endian" => Encoding::LittleEndian,
                    b"binary_big_endian" => Encoding::BigEndian,
                    _ => return Err(Error::Malformed),
                });
            }
            b"element" if count >= 3 => {
                let size = swift_integer(words[2]).filter(|size| *size >= 0);
                match size {
                    Some(size) if elements.len() < MAX_ELEMENTS => elements.push(Element {
                        name: words[1],
                        count: usize::try_from(size).map_err(|_| Error::Malformed)?,
                        properties: Vec::new(),
                    }),
                    _ => return Err(Error::Malformed),
                }
            }
            b"property" if count >= 3 => {
                let Some(element) = elements.last_mut().filter(|element| element.properties.len() < MAX_PROPERTIES)
                else {
                    return Err(Error::Malformed);
                };
                let property = if words[1] == b"list" {
                    if count < 5 {
                        return Err(Error::Malformed);
                    }
                    let (Some(count_kind), Some(kind)) = (Scalar::named(words[2]), Scalar::named(words[3])) else {
                        return Err(Error::Malformed);
                    };
                    Property { name: words[4], kind, count_kind: Some(count_kind) }
                } else {
                    let kind = Scalar::named(words[1]).ok_or(Error::Malformed)?;
                    Property { name: words[2], kind, count_kind: None }
                };
                element.properties.push(property);
            }
            b"end_header" => return Ok((encoding.ok_or(Error::Malformed)?, elements)),
            _ => {}
        }
    }
    Err(Error::Malformed)
}

fn vertex_slot(name: &[u8]) -> Option<usize> {
    match name {
        b"x" => Some(0),
        b"y" => Some(1),
        b"z" => Some(2),
        b"nx" => Some(3),
        b"ny" => Some(4),
        b"nz" => Some(5),
        _ => None,
    }
}

fn corner(index: i64) -> Corner {
    let value = u32::try_from(index).unwrap_or(ABSENT);
    Corner { position: value, normal: value, texcoord: ABSENT }
}

fn exact_index(value: f64) -> i64 {
    if value.fract() == 0.0 && (-9.223_372_036_854_776e18..9.223_372_036_854_776e18).contains(&value) {
        value as i64
    } else {
        -1
    }
}

pub fn read(bytes: &[u8], assembly: &mut Assembly) -> Result<(), Error> {
    let limits = *assembly.limits();
    let mut cursor = ByteCursor::new(bytes, 0);
    let (encoding, elements) = header(&mut cursor)?;
    let mut body = Body { cursor, encoding };
    let mut source = MeshSource::default();
    let mut corners: Vec<Corner> = Vec::new();
    let mut points: Vec<Vec3> = Vec::new();
    for element in &elements {
        if element.count > body.remaining() || (element.count != 0 && element.properties.is_empty()) {
            return Err(Error::Malformed);
        }
        match element.name {
            b"vertex" => vertices(element, &mut body, limits.max_vertices, assembly.threads(), &mut source)?,
            b"face" => read_faces(element, &mut body, limits.max_triangles * 3, &source, &mut corners, &mut points)?,
            b"tristrips" => faces(element, &mut body, limits.max_triangles * 3, &mut corners, |indices, corners| {
                let mut start = 0;
                for index in 0..indices.len() {
                    if indices[index] < 0 {
                        start = index + 1;
                    } else if index - start >= 2 {
                        let odd = (index - start) % 2 == 1;
                        corners.push(corner(indices[if odd { index - 1 } else { index - 2 }]));
                        corners.push(corner(indices[if odd { index - 2 } else { index - 1 }]));
                        corners.push(corner(indices[index]));
                    }
                }
            })?,
            _ => {
                for _ in 0..element.count {
                    for property in &element.properties {
                        body.skip(property)?;
                    }
                }
            }
        }
    }
    if source.normals.len() != source.positions.len() {
        source.normals.clear();
    }
    if source.normals.is_empty() {
        source.normals = crease::generate(&source.positions, &mut corners, false, assembly.threads());
        source.normals_unique = true;
    }
    let material = assembly.default_material()?;
    assembly.add(&source, &corners, &IDENTITY, material)
}

fn point(source: &MeshSource, index: usize) -> Vec3 {
    [source.positions[index * 3], source.positions[index * 3 + 1], source.positions[index * 3 + 2]]
}

fn vertices(
    element: &Element,
    body: &mut Body,
    max_vertices: usize,
    threads: usize,
    source: &mut MeshSource,
) -> Result<(), Error> {
    if element.count > max_vertices.saturating_sub(source.vertex_count()) {
        return Err(Error::TooComplex);
    }
    let mut present = [false; 6];
    let slots: Vec<Option<usize>> = element
        .properties
        .iter()
        .map(|property| {
            let slot = if property.count_kind.is_none() { vertex_slot(property.name) } else { None };
            if let Some(slot) = slot {
                present[slot] = true;
            }
            slot
        })
        .collect();
    if !(present[0] && present[1] && present[2]) {
        return Err(Error::Malformed);
    }
    let with_normals = present[3] && present[4] && present[5];
    let fixed =
        body.encoding != Encoding::Ascii && element.properties.iter().all(|property| property.count_kind.is_none());
    if fixed {
        let stride: usize = element.properties.iter().map(|property| property.kind.width()).sum();
        if let Some(total) = element.count.checked_mul(stride).filter(|total| *total <= body.remaining()) {
            let start = body.cursor.offset;
            let data = &body.cursor.bytes[start..start + total];
            let mut fields = Vec::new();
            let mut offset = 0;
            for (property, slot) in element.properties.iter().zip(&slots) {
                if let Some(slot) = slot {
                    fields.push((offset, property.kind, *slot));
                }
                offset += property.kind.width();
            }
            let decoder = Decoder { data, stride, big: body.encoding == Encoding::BigEndian, fields: &fields };
            decoder.run(element.count, with_normals, threads, source);
            body.cursor.offset = start + total;
            return Ok(());
        }
    }
    let mut values = [0.0f32; 6];
    source.positions.reserve(element.count * 3);
    if with_normals {
        source.normals.reserve(element.count * 3);
    }
    for _ in 0..element.count {
        for (property, slot) in element.properties.iter().zip(&slots) {
            if property.count_kind.is_some() {
                body.skip(property)?;
                continue;
            }
            let value = body.value(property.kind)?;
            if let Some(slot) = slot {
                values[*slot] = value as f32;
            }
        }
        source.positions.extend_from_slice(&values[..3]);
        if with_normals {
            source.normals.extend_from_slice(&values[3..]);
        }
    }
    Ok(())
}

struct Decoder<'a> {
    data: &'a [u8],
    stride: usize,
    big: bool,
    fields: &'a [(usize, Scalar, usize)],
}

#[inline(always)]
fn read_f32<const BIG: bool>(record: &[u8], at: usize) -> f32 {
    let raw = array::<4>(&record[at..]);
    if BIG { f32::from_be_bytes(raw) } else { f32::from_le_bytes(raw) }
}

impl Decoder<'_> {
    fn fill_xyz<const BIG: bool>(&self, first: usize, positions: &mut [f32], offsets: [usize; 3]) {
        if !BIG && self.stride == 12 && offsets == [0, 4, 8] {
            for (position, raw) in
                positions.as_chunks_mut::<3>().0.iter_mut().zip(self.data[first * 12..].as_chunks::<12>().0)
            {
                *position = [
                    f32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]),
                    f32::from_le_bytes([raw[4], raw[5], raw[6], raw[7]]),
                    f32::from_le_bytes([raw[8], raw[9], raw[10], raw[11]]),
                ];
            }
            return;
        }
        let [ox, oy, oz] = offsets;
        let records = self.data[first * self.stride..].chunks_exact(self.stride);
        for (position, record) in positions.as_chunks_mut::<3>().0.iter_mut().zip(records) {
            *position = [read_f32::<BIG>(record, ox), read_f32::<BIG>(record, oy), read_f32::<BIG>(record, oz)];
        }
    }

    fn fill_xyz_normals<const BIG: bool>(
        &self,
        first: usize,
        positions: &mut [f32],
        normals: &mut [f32],
        offsets: [usize; 6],
    ) {
        if !BIG && self.stride == 24 && offsets == [0, 4, 8, 12, 16, 20] {
            for ((position, normal), raw) in positions
                .as_chunks_mut::<3>()
                .0
                .iter_mut()
                .zip(normals.as_chunks_mut::<3>().0.iter_mut())
                .zip(self.data[first * 24..].as_chunks::<24>().0)
            {
                *position = [
                    f32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]),
                    f32::from_le_bytes([raw[4], raw[5], raw[6], raw[7]]),
                    f32::from_le_bytes([raw[8], raw[9], raw[10], raw[11]]),
                ];
                *normal = [
                    f32::from_le_bytes([raw[12], raw[13], raw[14], raw[15]]),
                    f32::from_le_bytes([raw[16], raw[17], raw[18], raw[19]]),
                    f32::from_le_bytes([raw[20], raw[21], raw[22], raw[23]]),
                ];
            }
            return;
        }
        let [ox, oy, oz, onx, ony, onz] = offsets;
        let records = self.data[first * self.stride..].chunks_exact(self.stride);
        for ((position, normal), record) in positions
            .as_chunks_mut::<3>()
            .0
            .iter_mut()
            .zip(normals.as_chunks_mut::<3>().0.iter_mut())
            .zip(records)
        {
            *position = [read_f32::<BIG>(record, ox), read_f32::<BIG>(record, oy), read_f32::<BIG>(record, oz)];
            *normal = [read_f32::<BIG>(record, onx), read_f32::<BIG>(record, ony), read_f32::<BIG>(record, onz)];
        }
    }

    fn fill(&self, first: usize, positions: &mut [f32], normals: &mut [f32], with_normals: bool) {
        if !with_normals
            && let [(ox, Scalar::Float32, 0), (oy, Scalar::Float32, 1), (oz, Scalar::Float32, 2)] = *self.fields
        {
            if self.big {
                self.fill_xyz::<true>(first, positions, [ox, oy, oz]);
            } else {
                self.fill_xyz::<false>(first, positions, [ox, oy, oz]);
            }
            return;
        }
        if with_normals
            && let [
                (ox, Scalar::Float32, 0),
                (oy, Scalar::Float32, 1),
                (oz, Scalar::Float32, 2),
                (onx, Scalar::Float32, 3),
                (ony, Scalar::Float32, 4),
                (onz, Scalar::Float32, 5),
            ] = *self.fields
        {
            if self.big {
                self.fill_xyz_normals::<true>(first, positions, normals, [ox, oy, oz, onx, ony, onz]);
            } else {
                self.fill_xyz_normals::<false>(first, positions, normals, [ox, oy, oz, onx, ony, onz]);
            }
            return;
        }
        let records = self.data[first * self.stride..].chunks_exact(self.stride);
        if with_normals {
            for ((position, normal), record) in positions
                .as_chunks_mut::<3>()
                .0
                .iter_mut()
                .zip(normals.as_chunks_mut::<3>().0.iter_mut())
                .zip(records)
            {
                let mut values = [0.0f32; 6];
                for (at, kind, slot) in self.fields {
                    values[*slot] = scalar(*kind, self.big, &record[*at..]) as f32;
                }
                *position = [values[0], values[1], values[2]];
                *normal = [values[3], values[4], values[5]];
            }
            return;
        }
        for (position, record) in positions.as_chunks_mut::<3>().0.iter_mut().zip(records) {
            let mut values = [0.0f32; 6];
            for (at, kind, slot) in self.fields {
                values[*slot] = scalar(*kind, self.big, &record[*at..]) as f32;
            }
            *position = [values[0], values[1], values[2]];
        }
    }

    fn run(&self, count: usize, with_normals: bool, threads: usize, source: &mut MeshSource) {
        let before = source.positions.len();
        source.positions.resize(before + count * 3, 0.0);
        let normals_before = source.normals.len();
        if with_normals {
            source.normals.resize(normals_before + count * 3, 0.0);
        }
        let positions = &mut source.positions[before..];
        let normals = &mut source.normals[normals_before..];
        let parts = parts(threads, count, 1 << 16);
        if parts <= 1 {
            self.fill(0, positions, normals, with_normals);
            return;
        }
        let per = count.div_ceil(parts).max(1);
        std::thread::scope(|scope| {
            let mut normals = normals;
            for (index, positions) in positions.chunks_mut(per * 3).enumerate() {
                let take = if with_normals { positions.len() } else { 0 };
                let (mine, rest) = std::mem::take(&mut normals).split_at_mut(take);
                normals = rest;
                share(scope, move || self.fill(index * per, positions, mine, with_normals));
            }
        });
    }
}

#[inline(always)]
fn decode_index<const BIG: bool, const SIGNED: bool>(raw: [u8; 4]) -> Corner {
    let value = if SIGNED {
        let index = if BIG { i32::from_be_bytes(raw) } else { i32::from_le_bytes(raw) };
        u32::try_from(index).unwrap_or(ABSENT)
    } else if BIG {
        u32::from_be_bytes(raw)
    } else {
        u32::from_le_bytes(raw)
    };
    Corner { position: value, normal: value, texcoord: ABSENT }
}

fn emit_face(indices: &[i64], source: &MeshSource, corners: &mut Vec<Corner>, points: &mut Vec<Vec3>) {
    if indices.len() == 3 {
        corners.extend(indices.iter().map(|index| corner(*index)));
        return;
    }
    points.clear();
    for index in indices {
        let known = *index >= 0 && (*index as usize) < source.vertex_count();
        points.push(if known { point(source, *index as usize) } else { [0.0; 3] });
    }
    polygon::triangles(points, |a, b, c| {
        corners.push(corner(indices[a]));
        corners.push(corner(indices[b]));
        corners.push(corner(indices[c]));
    });
}

fn read_binary_faces<const BIG: bool, const SIGNED: bool>(
    count_total: usize,
    kind: Scalar,
    body: &mut Body,
    limit: usize,
    source: &MeshSource,
    corners: &mut Vec<Corner>,
    points: &mut Vec<Vec3>,
) -> Result<(), Error> {
    let mut indices = Vec::new();
    let mut done = 0usize;
    let end = body.cursor.end;
    let start = body.cursor.offset;
    let hint = count_total.min(end.saturating_sub(start) / 13).min(limit.saturating_sub(corners.len()) / 3);
    corners.reserve(hint * 3);
    let bytes = &body.cursor.bytes[..end];
    let mut offset = start;
    while done < count_total {
        let batch = (count_total - done)
            .min(bytes.len().saturating_sub(offset) / 13)
            .min(limit.saturating_sub(corners.len()) / 3);
        let mut step = 0usize;
        while step < batch && bytes[offset] == 3 {
            let raw = &bytes[offset + 1..offset + 13];
            let a = decode_index::<BIG, SIGNED>([raw[0], raw[1], raw[2], raw[3]]);
            let b = decode_index::<BIG, SIGNED>([raw[4], raw[5], raw[6], raw[7]]);
            let c = decode_index::<BIG, SIGNED>([raw[8], raw[9], raw[10], raw[11]]);
            corners.extend_from_slice(&[a, b, c]);
            offset += 13;
            step += 1;
        }
        done += step;
        if done >= count_total {
            break;
        }
        body.cursor.offset = offset;
        let count = body.list_count(Scalar::Uint8)?;
        if count > limit {
            return Err(Error::TooComplex);
        }
        let next_start = body.cursor.offset;
        let stop = next_start + count * 4;
        let slice = body.cursor.bytes.get(next_start..stop).filter(|_| stop <= end).ok_or(Error::Malformed)?;
        body.cursor.offset = stop;
        offset = stop;
        indices.clear();
        decode_list(kind, BIG, slice, &mut indices);
        emit_face(&indices, source, corners, points);
        if corners.len() > limit {
            return Err(Error::TooComplex);
        }
        done += 1;
    }
    body.cursor.offset = offset;
    Ok(())
}

fn read_faces(
    element: &Element,
    body: &mut Body,
    limit: usize,
    source: &MeshSource,
    corners: &mut Vec<Corner>,
    points: &mut Vec<Vec3>,
) -> Result<(), Error> {
    if body.encoding != Encoding::Ascii
        && let [property] = element.properties.as_slice()
        && (property.name == b"vertex_indices" || property.name == b"vertex_index")
        && property.count_kind == Some(Scalar::Uint8)
        && matches!(property.kind, Scalar::Int32 | Scalar::Uint32)
    {
        let big = body.encoding == Encoding::BigEndian;
        let signed = property.kind == Scalar::Int32;
        return match (big, signed) {
            (false, true) => {
                read_binary_faces::<false, true>(element.count, property.kind, body, limit, source, corners, points)
            }
            (false, false) => {
                read_binary_faces::<false, false>(element.count, property.kind, body, limit, source, corners, points)
            }
            (true, true) => {
                read_binary_faces::<true, true>(element.count, property.kind, body, limit, source, corners, points)
            }
            (true, false) => {
                read_binary_faces::<true, false>(element.count, property.kind, body, limit, source, corners, points)
            }
        };
    }
    faces(element, body, limit, corners, |indices, corners| emit_face(indices, source, corners, points))
}

fn decode_list(kind: Scalar, big: bool, bytes: &[u8], out: &mut Vec<i64>) {
    match (kind, big) {
        (Scalar::Int32, false) => {
            out.extend(bytes.as_chunks::<4>().0.iter().map(|word| i64::from(i32::from_le_bytes(*word))))
        }
        (Scalar::Int32, true) => {
            out.extend(bytes.as_chunks::<4>().0.iter().map(|word| i64::from(i32::from_be_bytes(*word))))
        }
        (Scalar::Uint32, false) => {
            out.extend(bytes.as_chunks::<4>().0.iter().map(|word| i64::from(u32::from_le_bytes(*word))))
        }
        (Scalar::Uint32, true) => {
            out.extend(bytes.as_chunks::<4>().0.iter().map(|word| i64::from(u32::from_be_bytes(*word))))
        }
        (Scalar::Uint8, _) => out.extend(bytes.iter().map(|byte| i64::from(*byte))),
        _ => out.extend(bytes.chunks_exact(kind.width()).map(|chunk| exact_index(scalar(kind, big, chunk)))),
    }
}

fn faces(
    element: &Element,
    body: &mut Body,
    limit: usize,
    corners: &mut Vec<Corner>,
    mut emit: impl FnMut(&[i64], &mut Vec<Corner>),
) -> Result<(), Error> {
    let mut indices: Vec<i64> = Vec::new();
    for _ in 0..element.count {
        for property in &element.properties {
            let wanted = property.name == b"vertex_indices" || property.name == b"vertex_index";
            let Some(count_kind) = property.count_kind.filter(|_| wanted) else {
                body.skip(property)?;
                continue;
            };
            let count = body.list_count(count_kind)?;
            if count > limit {
                return Err(Error::TooComplex);
            }
            indices.clear();
            if body.encoding == Encoding::Ascii {
                for _ in 0..count {
                    indices.push(exact_index(body.value(property.kind)?));
                }
            } else {
                let start = body.cursor.offset;
                let stop = start + count * property.kind.width();
                let bytes =
                    body.cursor.bytes.get(start..stop).filter(|_| stop <= body.cursor.end).ok_or(Error::Malformed)?;
                body.cursor.offset = stop;
                decode_list(property.kind, body.encoding == Encoding::BigEndian, bytes, &mut indices);
            }
            emit(&indices, corners);
            if corners.len() > limit {
                return Err(Error::TooComplex);
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use crate::{Error, Limits, NoResources, read_with_threads};

    fn push_f32(out: &mut Vec<u8>, value: f32, big: bool) {
        if big {
            out.extend_from_slice(&value.to_be_bytes());
        } else {
            out.extend_from_slice(&value.to_le_bytes());
        }
    }

    fn push_u32(out: &mut Vec<u8>, value: u32, big: bool) {
        if big {
            out.extend_from_slice(&value.to_be_bytes());
        } else {
            out.extend_from_slice(&value.to_le_bytes());
        }
    }

    fn build_binary_ply(big: bool, signed: bool, extra_rgba: bool, faces: &[Vec<u32>]) -> Vec<u8> {
        let format = if big { "binary_big_endian" } else { "binary_little_endian" };
        let index_type = if signed { "int" } else { "uint" };
        let index_name = if signed { "vertex_indices" } else { "vertex_index" };
        let mut header = format!(
            "ply\nformat {format} 1.0\nelement vertex 4\nproperty float x\nproperty float y\nproperty float z\nproperty float nx\nproperty float ny\nproperty float nz\n"
        );
        if extra_rgba {
            header.push_str("property uchar red\nproperty uchar green\nproperty uchar blue\nproperty uchar alpha\n");
        }
        header.push_str(&format!(
            "element face {}\nproperty list uchar {index_type} {index_name}\nend_header\n",
            faces.len()
        ));
        let mut data = header.into_bytes();
        let vertices = [
            ([0.0f32, -0.0, 0.0], [0.0f32, 0.0, 1.0]),
            ([1.0, 0.0, 0.0], [0.0, 0.0, 1.0]),
            ([1.0, 1.0, 0.0], [0.0, 0.0, 1.0]),
            ([0.0, 1.0, 0.0], [0.0, 0.0, 1.0]),
        ];
        for (position, normal) in vertices {
            for value in position {
                push_f32(&mut data, value, big);
            }
            for value in normal {
                push_f32(&mut data, value, big);
            }
            if extra_rgba {
                data.extend_from_slice(&[10, 20, 30, 255]);
            }
        }
        for face in faces {
            data.push(face.len() as u8);
            for &index in face {
                push_u32(&mut data, index, big);
            }
        }
        data
    }

    #[test]
    fn binary_fast_paths_handle_layouts_mixed_faces_and_errors() {
        let valid = [vec![0, 1, 2], vec![], vec![0, 1, 2, 3], vec![0, 2, 3]];
        let with_absent = [vec![0, 1, 2], vec![], vec![u32::MAX, 1, 2], vec![0, 1, 2, 3], vec![0, 2, 3]];
        for big in [false, true] {
            for signed in [false, true] {
                for extra_rgba in [false, true] {
                    let data = build_binary_ply(big, signed, extra_rgba, &valid);
                    let payload = read_with_threads(&data, "ply", Limits::STANDARD, &NoResources, 1).unwrap();
                    assert_eq!(payload.meshes.len(), 1);
                    assert_eq!(payload.meshes[0].indices.len(), 12);
                    assert_eq!(payload.meshes[0].positions.len(), 12);
                    assert_eq!(payload.meshes[0].normals.len(), 12);

                    let absent = build_binary_ply(big, signed, extra_rgba, &with_absent);
                    let payload = read_with_threads(&absent, "ply", Limits::STANDARD, &NoResources, 1).unwrap();
                    assert_eq!(payload.meshes.len(), 1);
                    assert_eq!(payload.meshes[0].indices.len(), 12);
                    assert_eq!(payload.meshes[0].positions.len(), 12);
                    assert_eq!(payload.meshes[0].normals.len(), 0);
                }
                let mut truncated = build_binary_ply(big, signed, false, &[vec![0, 1, 2], vec![1, 2, 3]]);
                truncated.truncate(truncated.len() - 4);
                assert_eq!(
                    read_with_threads(&truncated, "ply", Limits::STANDARD, &NoResources, 1),
                    Err(Error::Malformed)
                );

                let mut tight = Limits::STANDARD;
                tight.max_triangles = 1;
                let too_many = build_binary_ply(big, signed, false, &[vec![0, 1, 2], vec![1, 2, 3]]);
                assert_eq!(read_with_threads(&too_many, "ply", tight, &NoResources, 1), Err(Error::TooComplex));
            }
        }
    }
}
