use crate::version::Version;
use crate::{Correction, blocks};

pub const LONGEST: usize = 7089;
const RANGES: [(usize, usize); 3] = [(1, 9), (10, 26), (27, 40)];
pub const COUNT_BITS: [[u32; 3]; 3] = [[10, 9, 8], [12, 11, 16], [14, 13, 16]];
const COSTS: [u32; 3] = [20, 33, 48];
const STEPS: [[u32; 3]; 3] = [[20, 33, 48], [NEVER, 33, 48], [NEVER, NEVER, 48]];
const NEVER: u32 = 1 << 30;
const NUMERIC: u8 = 0;
const ALPHANUMERIC: u8 = 1;
const LETTERS: &[u8; 45] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";
const VALUES: [u8; 256] = {
    let mut values = [0; 256];
    let mut index = 0;
    while index < 45 {
        values[LETTERS[index] as usize] = index as u8;
        index += 1;
    }
    values
};
const CLASSES: [u8; 256] = {
    let mut classes = [2; 256];
    let mut index = 0;
    while index < 45 {
        classes[LETTERS[index] as usize] = (index >= 10) as u8;
        index += 1;
    }
    classes
};

pub fn latin(text: &str) -> Option<Vec<u8>> {
    let mut bytes = Vec::with_capacity(text.len());
    for letter in text.chars() {
        if let Ok(byte) = u8::try_from(letter) {
            bytes.push(byte);
        } else {
            let last = bytes.last_mut()?;
            *last = composed(*last, letter)?;
        }
    }
    Some(bytes)
}

fn composed(base: u8, mark: char) -> Option<u8> {
    let (bases, letters) = match mark {
        '\u{300}' => ("AEIOUaeiou", "ÀÈÌÒÙàèìòù"),
        '\u{301}' => ("AEIOUYaeiouy", "ÁÉÍÓÚÝáéíóúý"),
        '\u{302}' => ("AEIOUaeiou", "ÂÊÎÔÛâêîôû"),
        '\u{303}' => ("ANOano", "ÃÑÕãñõ"),
        '\u{308}' => ("AEIOUaeiouy", "ÄËÏÖÜäëïöüÿ"),
        '\u{30A}' => ("Aa", "Åå"),
        '\u{327}' => ("Cc", "Çç"),
        _ => return None,
    };
    let place = bases.bytes().position(|letter| letter == base)?;
    letters.chars().nth(place).and_then(|letter| u8::try_from(letter).ok())
}

pub fn codewords(bytes: &[u8], correction: Correction) -> Option<(Version, Vec<u8>)> {
    if bytes.is_empty() || bytes.len() > LONGEST {
        return None;
    }
    let least: u32 = bytes.iter().map(|byte| COSTS[usize::from(CLASSES[usize::from(*byte)])]).sum();
    for (range, (first, last)) in RANGES.into_iter().enumerate() {
        let headers = COUNT_BITS[range].map(|bits| (4 + bits) * 6);
        let capacity = |number| Version(number).data_length(correction) as u32 * 48;
        if least + headers[0].min(headers[1]).min(headers[2]) > capacity(last) {
            continue;
        }
        let (cost, modes) = cheapest_split(bytes, headers);
        if let Some(number) = (first..=last).find(|&number| cost <= capacity(number)) {
            let version = Version(number);
            let data = pack(bytes, &modes, &COUNT_BITS[range], version.data_length(correction));
            return Some((version, blocks::interleave(&data, version, correction)));
        }
    }
    None
}

fn cheapest_split(bytes: &[u8], headers: [u32; 3]) -> (u32, Vec<u8>) {
    let mut costs = headers;
    let mut modes = Vec::with_capacity(bytes.len());
    let mut rest = bytes;
    while let [first, after @ ..] = rest {
        let class = CLASSES[usize::from(*first)];
        let ends: [u32; 3] = std::array::from_fn(|mode| costs[mode] + STEPS[usize::from(class)][mode]);
        let whole = ends.map(|end| end.div_ceil(6) * 6);
        let (least, source) = if whole[1] < whole[0] { (whole[1], 1) } else { (whole[0], 0) };
        let (least, source) = if whole[2] < least { (whole[2], 2) } else { (least, source) };
        let mut sources = 0;
        for target in 0..3 {
            let other = least + headers[target];
            sources |= (if other < ends[target] { source } else { target as u8 }) << (target * 2);
            costs[target] = other.min(ends[target]);
        }
        modes.push(sources);
        rest = after;
        if sources == class * 0b01_01_01 {
            let run = rest.iter().take_while(|byte| CLASSES[usize::from(**byte)] == class).count();
            let mode = usize::from(class);
            let end = ends[mode] + run as u32 * COSTS[mode];
            costs = headers.map(|header| end.div_ceil(6) * 6 + header);
            costs[mode] = end;
            modes.resize(modes.len() + run, sources);
            rest = &rest[run..];
        }
    }
    let mut mode = 0;
    for other in 1..3 {
        if costs[other] < costs[mode] {
            mode = other;
        }
    }
    let cost = costs[mode];
    for sources in modes.rchunks_mut(8) {
        let same = sources[0] & 3;
        if sources.iter().all(|sources| *sources == same * 0b01_01_01) {
            mode = usize::from(same);
            sources.fill(same);
        } else {
            for sources in sources.iter_mut().rev() {
                mode = usize::from(*sources >> (mode * 2) & 3);
                *sources = mode as u8;
            }
        }
    }
    (cost, modes)
}

struct Bits {
    bytes: Vec<u8>,
    at: usize,
    pending: u64,
    count: u32,
}

impl Bits {
    fn put(&mut self, value: u64, count: u32) {
        self.pending |= value << (64 - count) >> self.count;
        self.bytes[self.at..self.at + 8].copy_from_slice(&self.pending.to_be_bytes());
        self.count += count;
        self.at += self.count as usize / 8;
        self.pending = self.pending << (self.count / 8 * 4) << (self.count / 8 * 4);
        self.count %= 8;
    }

    fn put_groups(&mut self, part: &[u8], width: usize, base: u64, bits_per_byte: u32) {
        for groups in part.chunks(width * 5) {
            let (mut bits, mut count) = (0, 0);
            for group in groups.chunks(width) {
                let value = group.iter().fold(0, |sum, byte| sum * base + u64::from(VALUES[usize::from(*byte)]));
                let length = group.len() as u32 * bits_per_byte + 1;
                bits = bits << length | value;
                count += length;
            }
            self.put(bits, count);
        }
    }
}

fn pack(bytes: &[u8], modes: &[u8], count_bits: &[u32; 3], capacity: usize) -> Vec<u8> {
    let mut bits = Bits { bytes: vec![0; capacity + 8], at: 0, pending: 0, count: 0 };
    let mut rest = bytes;
    for run in modes.chunk_by(|first, second| first == second) {
        let (part, after) = rest.split_at(run.len());
        rest = after;
        bits.put(1 << run[0], 4);
        bits.put(part.len() as u64, count_bits[usize::from(run[0])]);
        match run[0] {
            NUMERIC => bits.put_groups(part, 3, 10, 3),
            ALPHANUMERIC => bits.put_groups(part, 2, 45, 5),
            _ => {
                for group in part.chunks(7) {
                    bits.put(group.iter().fold(0, |sum, byte| sum << 8 | u64::from(*byte)), group.len() as u32 * 8);
                }
            }
        }
    }
    let free = (capacity - bits.at) * 8 - bits.count as usize;
    let end = bits.at + (bits.count as usize + free.min(4)).div_ceil(8);
    let mut data = bits.bytes;
    data.truncate(capacity);
    for (index, byte) in data[end..].iter_mut().enumerate() {
        *byte = if index % 2 == 0 { 0xEC } else { 0x11 };
    }
    data
}
