const fn double(x: u8) -> u8 {
    x << 1 ^ if x & 128 != 0 { 0x1b } else { 0 }
}

const fn tables() -> ([u8; 256], [u8; 256]) {
    let mut forward = [0; 256];
    let mut backward = [0; 256];
    let (mut p, mut q) = (1u8, 1u8);
    forward[0] = 0x63;
    loop {
        p ^= double(p);
        q ^= q << 1;
        q ^= q << 2;
        q ^= q << 4;
        if q & 128 != 0 {
            q ^= 9
        }
        let value = q ^ q.rotate_left(1) ^ q.rotate_left(2) ^ q.rotate_left(3) ^ q.rotate_left(4) ^ 0x63;
        forward[p as usize] = value;
        backward[value as usize] = p;
        if p == 1 {
            break;
        }
    }
    (forward, backward)
}

const fn columns(inverse: bool) -> [[u32; 256]; 4] {
    let mut columns = [[0; 256]; 4];
    let mut i = 0;
    while i < 256 {
        let x = if inverse { SBOX.1[i] } else { SBOX.0[i] };
        let two = double(x);
        let four = double(two);
        let eight = double(four);
        let column = if inverse {
            [eight ^ four ^ two, eight ^ x, eight ^ four ^ x, eight ^ two ^ x]
        } else {
            [two, x, x, two ^ x]
        };
        let mut row = 0;
        while row < 4 {
            columns[row][i] = u32::from_le_bytes(column).rotate_left(8 * row as u32);
            row += 1;
        }
        i += 1;
    }
    columns
}

const SBOX: ([u8; 256], [u8; 256]) = tables();
static MIXED: [[u32; 256]; 4] = columns(false);
static UNMIXED: [[u32; 256]; 4] = columns(true);
type Block = [u8; 16];
type Words = [u32; 4];

pub(super) struct Blocks {
    keys: [Block; 15],
    rounds: usize,
}

impl Blocks {
    pub(super) fn new(key: &[u8]) -> Self {
        let size = key.len();
        let rounds = size / 4 + 6;
        let mut keys = [[0; 16]; 15];
        let bytes = keys.as_flattened_mut();
        bytes[..size].copy_from_slice(key);
        let mut power = 1;
        for offset in (size..16 * (rounds + 1)).step_by(4) {
            let mut word = [0; 4];
            word.copy_from_slice(&bytes[offset - 4..offset]);
            if offset % size == 0 {
                word.rotate_left(1);
                word = word.map(|x| SBOX.0[x as usize]);
                word[0] ^= power;
                power = double(power);
            } else if size > 24 && offset % size == 16 {
                word = word.map(|x| SBOX.0[x as usize]);
            }
            for (i, x) in word.into_iter().enumerate() {
                bytes[offset + i] = x ^ bytes[offset + i - size]
            }
        }
        Self { keys, rounds }
    }

    pub(super) fn encrypt(&self, data: &mut [u8], previous: Block) {
        let keys = self.keys.map(words);
        let (middle, last) = (&keys[1..self.rounds], keys[self.rounds]);
        let mut state = words(previous);
        for block in data.as_chunks_mut::<16>().0 {
            state = xor(xor(state, words(*block)), keys[0]);
            for &key in middle {
                state = xor(round::<1>(&MIXED, state), key);
            }
            state = xor(replaced::<1>(&SBOX.0, state), last);
            *block = bytes(state);
        }
    }

    pub(super) fn decrypt(&self, data: &mut [u8], previous: Block) {
        let mut keys = self.keys.map(words);
        for key in &mut keys[1..self.rounds] {
            *key = round::<0>(&UNMIXED, replaced::<0>(&SBOX.0, *key));
        }
        let (middle, last) = (&keys[1..self.rounds], keys[self.rounds]);
        let mut previous = words(previous);
        for block in data.as_chunks_mut::<16>().0 {
            let encrypted = words(*block);
            let mut state = xor(encrypted, last);
            for &key in middle.iter().rev() {
                state = xor(round::<3>(&UNMIXED, state), key);
            }
            state = xor(replaced::<3>(&SBOX.1, state), keys[0]);
            *block = bytes(xor(state, previous));
            previous = encrypted;
        }
    }
}

fn words(block: Block) -> Words {
    std::array::from_fn(|i| u32::from_le_bytes([block[4 * i], block[4 * i + 1], block[4 * i + 2], block[4 * i + 3]]))
}

fn bytes(state: Words) -> Block {
    let mut block = [0; 16];
    block.copy_from_slice(state.map(u32::to_le_bytes).as_flattened());
    block
}

fn xor(a: Words, b: Words) -> Words {
    std::array::from_fn(|i| a[i] ^ b[i])
}

fn byte<const STEP: usize>(state: Words, column: usize, row: usize) -> usize {
    usize::from((state[(column + row * STEP) % 4] >> (8 * row)) as u8)
}

fn round<const STEP: usize>(table: &[[u32; 256]; 4], state: Words) -> Words {
    let part = |i, row: usize| table[row][byte::<STEP>(state, i, row)];
    std::array::from_fn(|i| part(i, 0) ^ part(i, 1) ^ part(i, 2) ^ part(i, 3))
}

fn replaced<const STEP: usize>(table: &[u8; 256], state: Words) -> Words {
    std::array::from_fn(|i| u32::from_le_bytes(std::array::from_fn(|row| table[byte::<STEP>(state, i, row)])))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn product(a: u8, b: u8) -> u8 {
        (0..8).filter(|bit| b >> bit & 1 != 0).fold(0, |sum, bit| sum ^ (0..bit).fold(a, |x, _| double(x)))
    }

    fn plain(keys: &[Block], mut state: Block) -> Block {
        for (round, key) in keys.iter().enumerate() {
            if round > 0 {
                let moved: Block = std::array::from_fn(|i| SBOX.0[usize::from(state[(i + i % 4 * 4) % 16])]);
                let part = |i: usize, turn: usize| moved[i / 4 * 4 + (i + turn) % 4];
                let mixed = |i| product(part(i, 0), 2) ^ product(part(i, 1), 3) ^ part(i, 2) ^ part(i, 3);
                state = if round + 1 < keys.len() { std::array::from_fn(mixed) } else { moved };
            }
            state = std::array::from_fn(|i| state[i] ^ key[i]);
        }
        state
    }

    #[test]
    fn blocks_of_the_standard() {
        let clear: Block = std::array::from_fn(|i| i as u8 * 17);
        let encrypted: [(usize, u128); 3] = [
            (16, 0x69c4e0d86a7b0430d8cdb78070b4c55a),
            (24, 0xdda97ca4864cdfe06eaf70a0ec0d7191),
            (32, 0x8ea2b7ca516745bfeafc49904b496089),
        ];
        for (size, answer) in encrypted {
            let blocks = Blocks::new(&Vec::from_iter(0..size as u8));
            let mut data = clear;
            blocks.encrypt(&mut data, [0; 16]);
            assert_eq!(u128::from_be_bytes(data), answer);
            blocks.decrypt(&mut data, [0; 16]);
            assert_eq!(data, clear);
        }
    }

    #[test]
    fn quick_rounds_are_the_plain_ones() {
        let mut seed = 1u32;
        let mut random = || {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 24) as u8
        };
        for number in 0..600 {
            let mut bytes = |count: usize| (0..count).map(|_| random()).collect::<Vec<_>>();
            let blocks = Blocks::new(&bytes(16 + number % 3 * 8));
            let clear = bytes(number % 100);
            let vector = bytes(16).try_into().unwrap();
            let mut data = clear.clone();
            blocks.encrypt(&mut data, vector);
            let mut previous = vector;
            let mut expected = clear.clone();
            for block in expected.as_chunks_mut::<16>().0 {
                previous = plain(&blocks.keys[..=blocks.rounds], std::array::from_fn(|i| block[i] ^ previous[i]));
                *block = previous;
            }
            assert_eq!(data, expected);
            blocks.decrypt(&mut data, vector);
            assert_eq!(data, clear);
        }
    }
}
