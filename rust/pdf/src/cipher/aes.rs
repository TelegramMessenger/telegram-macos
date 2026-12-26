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

const SBOX: ([u8; 256], [u8; 256]) = tables();
type Block = [u8; 16];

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

    pub(super) fn encrypt(&self, data: &mut [u8], mut previous: Block) {
        for block in data.as_chunks_mut::<16>().0 {
            let mut state = previous;
            for i in 0..16 {
                state[i] ^= block[i] ^ self.keys[0][i]
            }
            for round in 1..=self.rounds {
                let input = state;
                for (i, x) in state.iter_mut().enumerate() {
                    *x = SBOX.0[input[(i + i % 4 * 4) % 16] as usize]
                }
                if round != self.rounds {
                    mix(&mut state, false)
                }
                for (x, k) in state.iter_mut().zip(self.keys[round]) {
                    *x ^= k
                }
            }
            previous = state;
            block.copy_from_slice(&state);
        }
    }

    pub(super) fn decrypt(&self, data: &mut [u8], mut previous: Block) {
        for block in data.as_chunks_mut::<16>().0 {
            let mut state = self.keys[self.rounds];
            for i in 0..16 {
                state[i] ^= block[i]
            }
            for round in (0..self.rounds).rev() {
                for (i, x) in state.into_iter().enumerate() {
                    state[(i + i % 4 * 4) % 16] = SBOX.1[x as usize]
                }
                for (x, k) in state.iter_mut().zip(self.keys[round]) {
                    *x ^= k
                }
                if round != 0 {
                    mix(&mut state, true)
                }
            }
            for i in 0..16 {
                let encrypted = block[i];
                block[i] = state[i] ^ previous[i];
                previous[i] = encrypted;
            }
        }
    }
}

fn mix(state: &mut Block, inverse: bool) {
    for column in state.as_chunks_mut::<4>().0 {
        if inverse {
            let even = double(double(column[0] ^ column[2]));
            let odd = double(double(column[1] ^ column[3]));
            column[0] ^= even;
            column[2] ^= even;
            column[1] ^= odd;
            column[3] ^= odd;
        }
        let first = column[0];
        let all = first ^ column[1] ^ column[2] ^ column[3];
        for i in 0..3 {
            column[i] ^= all ^ double(column[i] ^ column[i + 1])
        }
        column[3] ^= all ^ double(column[3] ^ first);
    }
}
