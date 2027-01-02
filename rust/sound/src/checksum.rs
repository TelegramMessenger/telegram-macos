const LANES: usize = 4;
const WORD: usize = 8;
const SHORT_LIMIT: usize = 128;

static TABLES: [[u32; 256]; WORD * LANES] = tables();

const fn tables() -> [[u32; 256]; WORD * LANES] {
    let mut tables = [[0; 256]; WORD * LANES];
    let mut lane = 0;
    while lane < WORD * LANES {
        let mut index = 0;
        while index < 256 {
            let mut value = if lane == 0 { (index as u32) << 24 } else { tables[lane - 1][index] };
            let mut bit = 0;
            while bit < 8 {
                value = if value & 0x8000_0000 == 0 { value << 1 } else { value << 1 ^ 0x04c1_1db7 };
                bit += 1;
            }
            tables[lane][index] = value;
            index += 1;
        }
        lane += 1;
    }
    tables
}

#[inline(always)]
fn step(before: u32, word: [u8; WORD], farthest: usize) -> u32 {
    let [a, b, c, d, e, f, g, h] = word;
    let [h0, h1, h2, h3] = (before ^ u32::from_be_bytes([a, b, c, d])).to_be_bytes();
    TABLES[farthest][usize::from(h0)]
        ^ TABLES[farthest - 1][usize::from(h1)]
        ^ TABLES[farthest - 2][usize::from(h2)]
        ^ TABLES[farthest - 3][usize::from(h3)]
        ^ TABLES[farthest - 4][usize::from(e)]
        ^ TABLES[farthest - 5][usize::from(f)]
        ^ TABLES[farthest - 6][usize::from(g)]
        ^ TABLES[farthest - 7][usize::from(h)]
}

pub fn checksum(start: u32, bytes: &[u8]) -> u32 {
    if bytes.len() >= SHORT_LIMIT {
        return checksum_lanes(start, bytes);
    }
    let (blocks, rest) = bytes.as_chunks::<16>();
    let value = blocks.iter().fold(start, |value, block| {
        let mut block = *block;
        for (byte, old) in block.iter_mut().zip(value.to_be_bytes()) {
            *byte ^= old;
        }
        block.iter().zip(TABLES[..16].iter().rev()).fold(0, |sum, (byte, table)| sum ^ table[usize::from(*byte)])
    });
    rest.iter().fold(value, |value, byte| value << 8 ^ TABLES[0][usize::from((value >> 24) as u8 ^ byte)])
}

#[inline(never)]
fn checksum_lanes(start: u32, bytes: &[u8]) -> u32 {
    let (words, rest) = bytes.as_chunks::<WORD>();
    let (groups, _) = words.as_chunks::<LANES>();
    let groups = &groups[..groups.len().saturating_sub(1)];
    let mut lanes = [start, 0, 0, 0];
    for group in groups {
        for (lane, word) in lanes.iter_mut().zip(group) {
            *lane = step(*lane, *word, WORD * LANES - 1);
        }
    }
    let mut lanes = lanes.into_iter();
    let mut value = 0;
    for word in &words[groups.len() * LANES..] {
        value = step(value ^ lanes.next().unwrap_or(0), *word, WORD - 1);
    }
    value ^= lanes.next().unwrap_or(0);
    rest.iter().fold(value, |value, byte| value << 8 ^ TABLES[0][usize::from((value >> 24) as u8 ^ byte)])
}

#[cfg(test)]
mod tests {
    use super::{SHORT_LIMIT, checksum};

    fn bit_by_bit(start: u32, bytes: &[u8]) -> u32 {
        bytes.iter().fold(start, |state, &byte| {
            (0..8).fold(state ^ (u32::from(byte) << 24), |value, _| {
                if value & 0x8000_0000 == 0 { value << 1 } else { value << 1 ^ 0x04c1_1db7 }
            })
        })
    }

    #[test]
    fn checksum_lanes_match_bitwise_reference() {
        let data: Vec<u8> = (0..320usize).map(|i| (i.wrapping_mul(73).wrapping_add(19)) as u8).collect();
        for start in [0, 0x1234_5678, u32::MAX] {
            for len in 0..=data.len() {
                assert_eq!(checksum(start, &data[..len]), bit_by_bit(start, &data[..len]), "start={start:#x} len={len}");
            }
            let split = SHORT_LIMIT + 13;
            let combined = checksum(checksum(start, &data[..split]), &data[split..]);
            assert_eq!(combined, bit_by_bit(start, &data));
            let short_split = SHORT_LIMIT - 5;
            let combined_short = checksum(checksum(start, &data[..short_split]), &data[short_split..]);
            assert_eq!(combined_short, bit_by_bit(start, &data));
        }
        let large: Vec<u8> = (0..16_384usize).map(|i| (i.wrapping_mul(131).wrapping_add(7)) as u8).collect();
        assert_eq!(checksum(0, &large), bit_by_bit(0, &large));
    }
}
