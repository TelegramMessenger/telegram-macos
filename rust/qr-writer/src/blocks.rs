use crate::Correction;
use crate::version::Version;

const DEGREES: [usize; 13] = [7, 10, 13, 15, 16, 17, 18, 20, 22, 24, 26, 28, 30];
const MULTIPLES: [[[Checks; 16]; 2]; 13] = {
    let mut tables = [[[[0; 4]; 16]; 2]; 13];
    let mut index = 0;
    while index < 13 {
        let divisor = divisor(DEGREES[index]);
        let mut factor = 0;
        while factor < 16 {
            tables[index][0][factor] = multiple(&divisor, factor as u8);
            tables[index][1][factor] = multiple(&divisor, (factor << 4) as u8);
            factor += 1;
        }
        index += 1;
    }
    tables
};

type Checks = [u64; 4];

const fn product(a: u8, b: u8) -> u8 {
    let (mut result, mut a, mut b) = (0, a as u32, b);
    while b != 0 {
        if b & 1 == 1 {
            result ^= a;
        }
        a = (a << 1) ^ ((a >> 7) * 0x11D);
        b >>= 1;
    }
    result as u8
}

const fn divisor(degree: usize) -> [u8; 32] {
    let mut result = [0; 32];
    result[degree - 1] = 1;
    let (mut root, mut step) = (1, 0);
    while step < degree {
        let mut index = 0;
        while index < degree {
            result[index] = product(result[index], root) ^ result[index + 1];
            index += 1;
        }
        root = product(root, 2);
        step += 1;
    }
    result
}

const fn multiple(divisor: &[u8; 32], factor: u8) -> Checks {
    let mut result = [0; 4];
    let mut index = 0;
    while index < 32 {
        result[index / 8] |= (product(divisor[index], factor) as u64) << (56 - index % 8 * 8);
        index += 1;
    }
    result
}

pub fn interleave(data: &[u8], version: Version, correction: Correction) -> Vec<u8> {
    let (count, check_length) = version.blocks(correction);
    let (short, long_count) = (data.len() / count, data.len() % count);
    let short_count = count - long_count;
    let [low, high] = &MULTIPLES[DEGREES.iter().position(|&degree| degree == check_length).unwrap_or(0)];
    let mut checks = vec![[0; 4]; count];
    let mut result = Vec::with_capacity(version.codeword_count() + 8);
    for index in 0..=short {
        for block in if index < short { 0 } else { short_count }..count {
            let byte = data[block * short + block.saturating_sub(short_count) + index];
            result.push(byte);
            let state: &mut Checks = &mut checks[block];
            let factor = usize::from(byte ^ (state[0] >> 56) as u8);
            let (low, high) = (&low[factor % 16], &high[factor / 16]);
            for word in 0..4 {
                let next = if word < 3 { state[word + 1] >> 56 } else { 0 };
                state[word] = (state[word] << 8 | next) ^ low[word] ^ high[word];
            }
        }
    }
    for index in 0..check_length {
        result.extend(checks.iter().map(|state| (state[index / 8] >> (56 - index % 8 * 8)) as u8));
    }
    result.extend([0; 8]);
    result
}
