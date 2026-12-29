use crate::wipe::wipe;
use std::array::from_fn;

pub const BLOCK: usize = 128;
pub const DIGEST: usize = 64;

const START: [u64; 8] = [
    0x6a09e667f3bcc908,
    0xbb67ae8584caa73b,
    0x3c6ef372fe94f82b,
    0xa54ff53a5f1d36f1,
    0x510e527fade682d1,
    0x9b05688c2b3e6c1f,
    0x1f83d9abfb41bd6b,
    0x5be0cd19137e2179,
];

const CONSTANTS: [u64; 80] = [
    0x428a2f98d728ae22,
    0x7137449123ef65cd,
    0xb5c0fbcfec4d3b2f,
    0xe9b5dba58189dbbc,
    0x3956c25bf348b538,
    0x59f111f1b605d019,
    0x923f82a4af194f9b,
    0xab1c5ed5da6d8118,
    0xd807aa98a3030242,
    0x12835b0145706fbe,
    0x243185be4ee4b28c,
    0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f,
    0x80deb1fe3b1696b1,
    0x9bdc06a725c71235,
    0xc19bf174cf692694,
    0xe49b69c19ef14ad2,
    0xefbe4786384f25e3,
    0x0fc19dc68b8cd5b5,
    0x240ca1cc77ac9c65,
    0x2de92c6f592b0275,
    0x4a7484aa6ea6e483,
    0x5cb0a9dcbd41fbd4,
    0x76f988da831153b5,
    0x983e5152ee66dfab,
    0xa831c66d2db43210,
    0xb00327c898fb213f,
    0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2,
    0xd5a79147930aa725,
    0x06ca6351e003826f,
    0x142929670a0e6e70,
    0x27b70a8546d22ffc,
    0x2e1b21385c26c926,
    0x4d2c6dfc5ac42aed,
    0x53380d139d95b3df,
    0x650a73548baf63de,
    0x766a0abb3c77b2a8,
    0x81c2c92e47edaee6,
    0x92722c851482353b,
    0xa2bfe8a14cf10364,
    0xa81a664bbc423001,
    0xc24b8b70d0f89791,
    0xc76c51a30654be30,
    0xd192e819d6ef5218,
    0xd69906245565a910,
    0xf40e35855771202a,
    0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8,
    0x1e376c085141ab53,
    0x2748774cdf8eeb99,
    0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63,
    0x4ed8aa4ae3418acb,
    0x5b9cca4f7763e373,
    0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc,
    0x78a5636f43172f60,
    0x84c87814a1f0ab72,
    0x8cc702081a6439ec,
    0x90befffa23631e28,
    0xa4506cebde82bde9,
    0xbef9a3f7b2c67915,
    0xc67178f2e372532b,
    0xca273eceea26619c,
    0xd186b8c721c0c207,
    0xeada7dd6cde0eb1e,
    0xf57d4f7fee6ed178,
    0x06f067aa72176fba,
    0x0a637dc5a2c898a6,
    0x113f9804bef90dae,
    0x1b710b35131c471b,
    0x28db77f523047d84,
    0x32caab7b40c72493,
    0x3c9ebe0a15c9bebc,
    0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6,
    0x597f299cfc657e2a,
    0x5fcb6fab3ad6faec,
    0x6c44198c4a475817,
];

#[derive(Clone)]
pub struct Sha512 {
    state: [u64; 8],
    pending: [u8; BLOCK],
    length: u128,
}

impl Default for Sha512 {
    fn default() -> Self {
        Self { state: START, pending: [0; BLOCK], length: 0 }
    }
}

impl Sha512 {
    pub fn hash(parts: &[&[u8]]) -> [u8; DIGEST] {
        let mut digest = Self::default();
        for part in parts {
            digest.update(part);
        }
        digest.finish()
    }

    pub fn update(&mut self, mut bytes: &[u8]) {
        let used = (self.length % BLOCK as u128) as usize;
        self.length += bytes.len() as u128;
        if used > 0 {
            let (first, rest) = bytes.split_at(bytes.len().min(BLOCK - used));
            self.pending[used..used + first.len()].copy_from_slice(first);
            if used + first.len() < BLOCK {
                return;
            }
            compress(&mut self.state, &[self.pending]);
            bytes = rest;
        }
        let (blocks, rest) = bytes.as_chunks();
        compress(&mut self.state, blocks);
        self.pending[..rest.len()].copy_from_slice(rest);
    }

    pub fn finish(&self) -> [u8; DIGEST] {
        let used = (self.length % BLOCK as u128) as usize;
        let mut state = self.state;
        let mut tail = [0; BLOCK * 2];
        tail[..used].copy_from_slice(&self.pending[..used]);
        tail[used] = 0x80;
        let end = if used < BLOCK - 16 { BLOCK } else { BLOCK * 2 };
        tail[end - 16..end].copy_from_slice(&(self.length * 8).to_be_bytes());
        compress(&mut state, tail[..end].as_chunks().0);
        wipe(&mut tail);
        from_fn(|index| state[index / 8].to_be_bytes()[index % 8])
    }
}

impl Drop for Sha512 {
    fn drop(&mut self) {
        wipe(&mut self.state);
        wipe(&mut self.pending);
    }
}

pub fn authenticate(key: &[u8], message: &[u8]) -> [u8; DIGEST] {
    let mut block = [0; BLOCK];
    if key.len() > BLOCK {
        block[..DIGEST].copy_from_slice(&Sha512::hash(&[key]));
    } else {
        block[..key.len()].copy_from_slice(key);
    }
    let [mut inner, mut outer] = [0x36, 0x5c].map(|pad| block.map(|byte| byte ^ pad));
    let mut digest = Sha512::hash(&[&inner, message]);
    let code = Sha512::hash(&[&outer, &digest]);
    wipe(&mut digest);
    wipe(&mut block);
    wipe(&mut inner);
    wipe(&mut outer);
    code
}

fn compress(state: &mut [u64; 8], blocks: &[[u8; BLOCK]]) {
    for block in blocks {
        let mut words: [u64; 16] = from_fn(|index| u64::from_be_bytes(from_fn(|byte| block[index * 8 + byte])));
        let mut mixed = *state;
        for (group, constants) in CONSTANTS.as_chunks::<16>().0.iter().enumerate() {
            if group > 0 {
                expand(&mut words);
            }
            rounds(&mut mixed, &words, constants);
        }
        for (word, mixed) in state.iter_mut().zip(mixed) {
            *word = word.wrapping_add(mixed);
        }
    }
}

#[inline(always)]
fn expand(words: &mut [u64; 16]) {
    macro_rules! expanded {
        ($($index:literal)*) => {
            $(let (early, late) = (words[($index + 1) % 16], words[($index + 14) % 16]);
            words[$index] = words[$index]
                .wrapping_add(early.rotate_right(1) ^ early.rotate_right(8) ^ early >> 7)
                .wrapping_add(words[($index + 9) % 16])
                .wrapping_add(late.rotate_right(19) ^ late.rotate_right(61) ^ late >> 6);)*
        };
    }
    expanded!(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15);
}

#[inline(always)]
fn rounds(state: &mut [u64; 8], words: &[u64; 16], constants: &[u64; 16]) {
    macro_rules! mixed {
        ($($index:literal)*) => {
            $(let [a, b, c, e, f, g, h] = [0, 1, 2, 4, 5, 6, 7].map(|letter| state[(letter + 16 - $index) % 8]);
            let first = h
                .wrapping_add(e.rotate_right(14) ^ e.rotate_right(18) ^ e.rotate_right(41))
                .wrapping_add((f ^ g) & e ^ g)
                .wrapping_add(words[$index])
                .wrapping_add(constants[$index]);
            let second = (a.rotate_right(28) ^ a.rotate_right(34) ^ a.rotate_right(39)).wrapping_add(a & b | c & (a | b));
            state[(19 - $index) % 8] = state[(19 - $index) % 8].wrapping_add(first);
            state[(23 - $index) % 8] = first.wrapping_add(second);)*
        };
    }
    mixed!(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15);
}
