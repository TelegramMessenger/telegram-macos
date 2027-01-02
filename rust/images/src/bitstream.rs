const MAXIMUM_UNITS: usize = 1024;
const MAXIMUM_OTHER_BYTES: usize = 1 << 16;

pub fn holds_one_picture(is_av1: bool, configuration: &[u8], data: &[u8]) -> bool {
    if is_av1 { frames(data) == Some(1) } else { pictures(data, configuration) == Some(1) }
}

fn pictures(data: &[u8], configuration: &[u8]) -> Option<usize> {
    if configuration.len() < 23 || configuration[0] != 1 {
        return None;
    }
    let mut at = 23;
    let mut sets = 0;
    let mut listed = usize::from(configuration[22]);
    for _ in 0..configuration[22] {
        let header = configuration.get(at..at + 3)?;
        let count = usize::from(header[1]) << 8 | usize::from(header[2]);
        at += 3;
        listed += count;
        if listed > MAXIMUM_UNITS {
            return None;
        }
        for _ in 0..count {
            let header = configuration.get(at..at + 2)?;
            let length = usize::from(header[0]) << 8 | usize::from(header[1]);
            at += 2;
            if length < 2 || length > configuration.len() - at || holds_start_code(&configuration[at..at + length]) {
                return None;
            }
            if configuration[at] >> 1 & 63 == 33 {
                sets += 1;
            }
            at += length;
        }
    }
    if sets > 1 {
        return None;
    }
    let width = usize::from(configuration[21] & 3) + 1;
    let (mut found, mut units, mut other) = (0, 0, 0);
    at = 0;
    while at < data.len() {
        if width > data.len() - at {
            return None;
        }
        let length = data[at..at + width].iter().fold(0usize, |length, &byte| length << 8 | usize::from(byte));
        at += width;
        if length < 2 || length > data.len() - at || holds_start_code(&data[at..at + length]) {
            return None;
        }
        let kind = data[at] >> 1 & 63;
        units += 1;
        if kind >= 32 {
            other += length;
        }
        if kind == 33 || units > MAXIMUM_UNITS || other > MAXIMUM_OTHER_BYTES {
            return None;
        }
        if kind < 32 && length > 2 && data[at + 2] & 0x80 != 0 {
            found += 1;
        }
        at += length;
    }
    Some(found)
}

fn holds_start_code(unit: &[u8]) -> bool {
    const BLOCK: usize = 64;
    let mut at = 0;
    while at + BLOCK + 2 <= unit.len() {
        let first: &[u8; BLOCK] = unit[at..at + BLOCK].try_into().unwrap();
        let second: &[u8; BLOCK] = unit[at + 1..at + 1 + BLOCK].try_into().unwrap();
        let third: &[u8; BLOCK] = unit[at + 2..at + 2 + BLOCK].try_into().unwrap();
        let mut found = 0u8;
        for i in 0..BLOCK {
            found |= u8::from((first[i] | second[i] == 0) & (third[i] < 3));
        }
        if found != 0 {
            return true;
        }
        at += BLOCK;
    }
    unit[at..].windows(3).any(|three| three[0] | three[1] == 0 && three[2] < 3)
}

fn frames(data: &[u8]) -> Option<usize> {
    let (mut at, mut found, mut units) = (0, 0, 0);
    while at < data.len() {
        let header = data[at];
        at += if header & 4 == 0 { 1 } else { 2 };
        let length = if header & 2 == 0 {
            data.len().checked_sub(at)?
        } else {
            let (mut value, mut shift, mut byte) = (0usize, 0, 0x80u8);
            while byte & 0x80 != 0 {
                if shift >= 35 || at >= data.len() {
                    return None;
                }
                byte = data[at];
                value |= usize::from(byte & 0x7f) << shift;
                shift += 7;
                at += 1;
            }
            value
        };
        if length > data.len() - at {
            return None;
        }
        let kind = header >> 3 & 15;
        units += 1;
        if !((1..=6).contains(&kind) || kind == 15) || units > MAXIMUM_UNITS {
            return None;
        }
        if kind == 3 || kind == 6 {
            found += 1;
        }
        at += length;
    }
    Some(found)
}
