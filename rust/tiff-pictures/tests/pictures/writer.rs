use std::collections::BTreeMap;

const BYTES: [u16; 2] = [34675, 347];
const PLACES: [u16; 4] = [273, 279, 324, 325];
const RATIOS: [u16; 4] = [282, 283, 529, 532];

#[derive(Clone)]
pub struct Writer {
    pub is_little: bool,
    pub fields: BTreeMap<u16, Vec<i64>>,
    pub cells: Vec<Vec<u8>>,
}

impl Writer {
    pub fn new(width: usize, height: usize, cells: Vec<Vec<u8>>) -> Self {
        let fields = [(256, width as i64), (257, height as i64), (258, 8), (259, 1), (262, 1), (277, 1)];
        let fields = fields.into_iter().chain([(278, height as i64)]).map(|(tag, value)| (tag, vec![value])).collect();
        Self { is_little: true, fields, cells }
    }

    pub fn gray(width: usize, values: &[u8]) -> Self {
        Self::new(width, values.len() / width, vec![values.to_vec()])
    }

    pub fn samples(self, bits: i64, samples: usize, photometric: i64) -> Self {
        self.with(258, &vec![bits; samples]).with(277, &[samples as i64]).with(262, &[photometric])
    }

    pub fn floats(self, bits: i64, samples: usize, photometric: i64) -> Self {
        self.samples(bits, samples, photometric).with(339, &vec![3; samples])
    }

    pub fn with(mut self, tag: u16, values: &[i64]) -> Self {
        self.fields.insert(tag, values.to_vec());
        self
    }

    pub fn with_all(self, fields: &[(u16, &[i64])]) -> Self {
        fields.iter().fold(self, |writer, (tag, values)| writer.with(*tag, values))
    }

    pub fn without(mut self, tag: u16) -> Self {
        self.fields.remove(&tag);
        self
    }

    pub fn tiles(self, width: i64, height: i64) -> Self {
        self.without(278).with(322, &[width]).with(323, &[height])
    }

    pub fn order(mut self, is_little: bool) -> Self {
        self.is_little = is_little;
        self
    }

    pub fn file(&self) -> Vec<u8> {
        file(std::slice::from_ref(self), 0, false)
    }
}

pub fn file(pages: &[Writer], next: i64, is_big: bool) -> Vec<u8> {
    let is_little = pages[0].is_little;
    let number = |value: i64, size: usize| {
        if is_little { value.to_le_bytes()[..size].to_vec() } else { value.to_be_bytes()[8 - size..].to_vec() }
    };
    let word = if is_big { 8 } else { 4 };
    let align = |file: &mut Vec<u8>| file.resize(if is_big { file.len().next_multiple_of(8) } else { file.len() }, 0);
    let mut file = if is_little { b"II".to_vec() } else { b"MM".to_vec() };
    file.extend(number(if is_big { 43 } else { 42 }, 2));
    if is_big {
        file.extend([number(8, 2), number(0, 2)].concat());
    }
    let mut link = file.len();
    file.extend(number(0, word));
    for page in pages {
        let (mut fields, mut offsets) = (page.fields.clone(), Vec::new());
        for cell in &page.cells {
            align(&mut file);
            offsets.push(file.len() as i64);
            file.extend(cell);
        }
        let (places, sizes) = if fields.contains_key(&322) { (324, 325) } else { (273, 279) };
        fields.entry(places).or_insert(offsets);
        fields.entry(sizes).or_insert(page.cells.iter().map(|cell| cell.len() as i64).collect());
        fields.retain(|_, values| !values.is_empty());
        let mut entries = Vec::new();
        for (tag, values) in &fields {
            let is_ratio = RATIOS.contains(tag);
            let size = if BYTES.contains(tag) {
                1
            } else if PLACES.contains(tag) {
                word
            } else {
                4
            };
            let kind = if is_ratio {
                5
            } else {
                [(1, 7), (8, 16)].iter().find(|pair| pair.0 == size).map_or(4, |pair| pair.1)
            };
            let count = if is_ratio { values.len() / 2 } else { values.len() };
            entries.extend([number((*tag).into(), 2), number(kind, 2), number(count as i64, word)].concat());
            let mut bytes: Vec<u8> = values.iter().flat_map(|value| number(*value, size)).collect();
            if bytes.len() > word {
                align(&mut file);
                entries.extend(number(file.len() as i64, word));
                file.extend(bytes);
            } else {
                bytes.resize(word, 0);
                entries.extend(bytes);
            }
        }
        align(&mut file);
        let start = number(file.len() as i64, word);
        file[link..link + word].copy_from_slice(&start);
        file.extend(number(fields.len() as i64, if is_big { 8 } else { 2 }));
        file.extend(entries);
        link = file.len();
        file.extend(number(0, word));
    }
    file[link..link + word].copy_from_slice(&number(next, word));
    file
}

pub fn packed(codes: &[(u32, usize)], is_reversed: bool) -> Vec<u8> {
    let (mut bytes, mut place) = (Vec::new(), 0);
    for (code, length) in codes {
        for bit in 0..*length {
            if place % 8 == 0 {
                bytes.push(0);
            }
            let value = code >> if is_reversed { bit } else { length - 1 - bit } & 1;
            *bytes.last_mut().unwrap() |= (value as u8) << if is_reversed { place % 8 } else { 7 - place % 8 };
            place += 1;
        }
    }
    bytes
}

pub fn lzw(raw: &[u8]) -> Vec<u8> {
    let (mut codes, mut next, mut width) = (vec![(256, 9)], 258, 9);
    for byte in raw {
        codes.push((u32::from(*byte), width));
        next += 1;
        if next == (1 << width) - 1 && width < 12 {
            width += 1;
        }
        if next == 4094 {
            codes.push((256, width));
            (next, width) = (258, 9);
        }
    }
    codes.push((257, width));
    packed(&codes, false)
}

pub fn pack_bits(raw: &[u8]) -> Vec<u8> {
    raw.chunks(128).flat_map(|chunk| [&[chunk.len() as u8 - 1], chunk].concat()).collect()
}

pub fn adler(bytes: &[u8]) -> u32 {
    let (a, b) = bytes.iter().fold((1, 0), |(a, b), byte| {
        let a = (a + u32::from(*byte)) % 65521;
        (a, (b + a) % 65521)
    });
    b << 16 | a
}

pub fn zlib(raw: &[u8]) -> Vec<u8> {
    let mut out = vec![0x78, 0x01];
    let count = raw.len().div_ceil(65535);
    for (index, chunk) in raw.chunks(65535).enumerate() {
        out.push(u8::from(index + 1 == count));
        out.extend((chunk.len() as u16).to_le_bytes());
        out.extend((!(chunk.len() as u16)).to_le_bytes());
        out.extend(chunk);
    }
    out.extend(adler(raw).to_be_bytes());
    out
}

fn half(value: f32) -> u16 {
    let bits = value.to_bits();
    let sign = (bits >> 16 & 0x8000) as u16;
    let power = (bits >> 23 & 0xff) as i32 - 127;
    let part = bits & 0x7f_ffff;
    match power {
        128 if part == 0 => sign | 0x7c00,
        128 => sign | 0x7c00 | (part >> 13).max(1) as u16,
        16.. => sign | 0x7c00,
        ..-24 => sign,
        -24..-14 => {
            let shift = -1 - power;
            sign | (((part | 0x80_0000) + (1 << (shift - 1))) >> shift) as u16
        }
        _ => (sign | ((power + 15) << 10) as u16).wrapping_add(((part + 0x1000) >> 13) as u16),
    }
}

pub fn float(value: f32, bits: i64, is_little: bool) -> Vec<u8> {
    match (bits, is_little) {
        (32, true) => value.to_le_bytes().to_vec(),
        (32, false) => value.to_be_bytes().to_vec(),
        (_, true) => half(value).to_le_bytes().to_vec(),
        (_, false) => half(value).to_be_bytes().to_vec(),
    }
}

pub fn floats(values: &[f32], bits: i64) -> Vec<u8> {
    values.iter().flat_map(|value| float(*value, bits, true)).collect()
}

pub fn words(values: &[u32], is_little: bool) -> Vec<u8> {
    values.iter().flat_map(|value| if is_little { value.to_le_bytes() } else { value.to_be_bytes() }).collect()
}

pub fn predicted_floats(values: &[f32], bits: i64, step: usize) -> Vec<u8> {
    let size = bits as usize / 8;
    let big: Vec<u8> = values.iter().flat_map(|value| float(*value, bits, false)).collect();
    let mut planes: Vec<u8> = (0..size).flat_map(|plane| big.iter().skip(plane).step_by(size).copied()).collect();
    for index in (step..planes.len()).rev() {
        planes[index] = planes[index].wrapping_sub(planes[index - step]);
    }
    planes
}
