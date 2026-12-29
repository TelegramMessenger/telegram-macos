use std::array::from_fn;
use telegram_digests::wipe;

pub const BLOCK: usize = 64;
pub const DIGEST: usize = 32;
pub const LANES: usize = 4;

pub type State = [u32; 8];
pub type Digest = [u8; DIGEST];
type Lanes = [u32; LANES];

const FEWEST_LANES: usize = 3;

const START: State = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];

const CONSTANTS: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98,
    0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8,
    0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819,
    0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
    0xc67178f2,
];

#[inline(always)]
fn round(state: &mut State, index: usize, word: u32) {
    let place = |letter: usize| (letter + 64 - index) % 8;
    let [a, b, c, e, f, g, h] = [0, 1, 2, 4, 5, 6, 7].map(|letter| state[place(letter)]);
    let first = h
        .wrapping_add(e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25))
        .wrapping_add((f ^ g) & e ^ g)
        .wrapping_add(CONSTANTS[index])
        .wrapping_add(word);
    let second = (a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22)).wrapping_add(a & b | c & (a | b));
    state[place(3)] = state[place(3)].wrapping_add(first);
    state[place(7)] = first.wrapping_add(second);
}

#[inline(always)]
fn expand(words: &mut [u32; 16], index: usize) -> u32 {
    let (early, late) = (words[(index + 1) % 16], words[(index + 14) % 16]);
    let word = words[index % 16]
        .wrapping_add(early.rotate_right(7) ^ early.rotate_right(18) ^ early >> 3)
        .wrapping_add(words[(index + 9) % 16])
        .wrapping_add(late.rotate_right(17) ^ late.rotate_right(19) ^ late >> 10);
    words[index % 16] = word;
    word
}

macro_rules! unrolled {
    ($body:ident: $($index:literal)*) => { $($body!($index);)* };
}

#[inline(always)]
fn compress_words(state: &mut State, mut words: [u32; 16]) {
    let mut mixed = *state;
    macro_rules! early {
        ($index:literal) => {
            round(&mut mixed, $index, words[$index]);
        };
    }
    macro_rules! later {
        ($index:literal) => {
            let word = expand(&mut words, $index);
            round(&mut mixed, $index, word);
        };
    }
    unrolled!(early: 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15);
    unrolled!(later: 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39);
    unrolled!(later: 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63);
    for index in 0..8 {
        state[index] = state[index].wrapping_add(mixed[index]);
    }
}

fn compress(state: &mut State, blocks: &[[u8; BLOCK]]) {
    for block in blocks {
        compress_words(state, from_fn(|index| word(block, index)));
    }
}

#[inline(always)]
fn word(block: &[u8; BLOCK], index: usize) -> u32 {
    u32::from_be_bytes(from_fn(|byte| block[index * 4 + byte]))
}

pub fn compress_all(states: &mut [State; LANES], messages: [&[u8]; LANES]) {
    let mut messages = messages.map(|message| message.as_chunks::<BLOCK>().0);
    loop {
        let waiting = messages.into_iter().filter(|blocks| !blocks.is_empty());
        let Some(some) = waiting.clone().min_by_key(|blocks| blocks.len()) else { return };
        if waiting.count() < FEWEST_LANES {
            break;
        }
        let count = some.len();
        let parts = messages.map(|blocks| if blocks.is_empty() { some } else { &blocks[..count] });
        let mut mixed: [Lanes; 8] = from_fn(|letter| from_fn(|lane| states[lane][letter]));
        for place in 0..count {
            let blocks = parts.map(|part| &part[place]);
            let words = from_fn(|index| blocks.map(|block| word(block, index)));
            compress_block_of_lanes(&mut mixed, &words);
        }
        for (lane, blocks) in messages.iter_mut().enumerate().filter(|(_, blocks)| !blocks.is_empty()) {
            states[lane] = from_fn(|letter| mixed[letter][lane]);
            *blocks = &blocks[count..];
        }
    }
    for (state, blocks) in states.iter_mut().zip(messages) {
        compress(state, blocks);
    }
}

#[inline(never)]
fn compress_block_of_lanes(state: &mut [Lanes; 8], words: &[Lanes; 16]) {
    for lane in 0..LANES {
        let mut own = [0; 8];
        for letter in 0..8 {
            own[letter] = state[letter][lane];
        }
        let mut own_words = [0; 16];
        for index in 0..16 {
            own_words[index] = words[index][lane];
        }
        compress_words(&mut own, own_words);
        for letter in 0..8 {
            state[letter][lane] = own[letter];
        }
    }
}

fn digest(state: &State) -> Digest {
    from_fn(|index| state[index / 4].to_be_bytes()[index % 4])
}

fn finish(mut state: State, rest: &[u8], length: u64) -> State {
    let (blocks, rest) = rest.as_chunks::<BLOCK>();
    compress(&mut state, blocks);
    let mut tail = [0; BLOCK * 2];
    tail[..rest.len()].copy_from_slice(rest);
    tail[rest.len()] = 0x80;
    let end = if rest.len() < BLOCK - 8 { BLOCK } else { BLOCK * 2 };
    tail[end - 8..end].copy_from_slice(&(length * 8).to_be_bytes());
    compress(&mut state, tail[..end].as_chunks().0);
    wipe(&mut tail);
    state
}

pub fn hash(message: &[u8]) -> Digest {
    digest(&finish(START, message, message.len() as u64))
}

pub struct Mac {
    inner: State,
    outer: State,
}

impl Mac {
    pub fn new(key: &[u8]) -> Self {
        let mut block = [0; BLOCK];
        if key.len() > BLOCK {
            block[..DIGEST].copy_from_slice(&hash(key));
        } else {
            block[..key.len()].copy_from_slice(key);
        }
        let [inner, outer] = [0x36, 0x5c].map(|pad| {
            let mut padded = block.map(|byte| byte ^ pad);
            let mut state = START;
            compress(&mut state, &[padded]);
            wipe(&mut padded);
            state
        });
        wipe(&mut block);
        Self { inner, outer }
    }

    pub fn start(&self) -> State {
        self.inner
    }

    pub fn finish(&self, state: State, rest: &[u8], length: u64) -> Digest {
        digest(&self.close(finish(state, rest, BLOCK as u64 + length)))
    }

    pub fn authenticate(&self, message: &[u8]) -> Digest {
        self.finish(self.inner, message, message.len() as u64)
    }

    fn close(&self, inner: State) -> State {
        self.compress_digest(self.outer, inner)
    }

    #[inline(always)]
    fn compress_digest(&self, mut state: State, digest: State) -> State {
        let mut words = [0; 16];
        words[..8].copy_from_slice(&digest);
        words[8] = 0x8000_0000;
        words[15] = ((BLOCK + DIGEST) * 8) as u32;
        compress_words(&mut state, words);
        state
    }

    pub fn stretch(&self, salt: &[u8], iterations: u32) -> Digest {
        let message = [salt, &1u32.to_be_bytes()].concat();
        let mut block = self.close(finish(self.inner, &message, (BLOCK + message.len()) as u64));
        let mut derived = block;
        for _ in 1..iterations {
            block = self.close(self.compress_digest(self.inner, block));
            for index in 0..8 {
                derived[index] ^= block[index];
            }
        }
        wipe(&mut block);
        digest(&derived)
    }
}

impl Drop for Mac {
    fn drop(&mut self) {
        wipe(&mut self.inner);
        wipe(&mut self.outer);
    }
}

#[cfg(test)]
mod tests {
    use super::{LANES, Mac, START, compress_all, digest, finish, hash};
    use crate::seal::hexadecimal;
    use std::array::from_fn;

    #[test]
    fn messages_of_the_standard() {
        for (message, expected) in [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            (
                "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
                "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
            ),
        ] {
            assert_eq!(hexadecimal(&hash(message.as_bytes())), expected);
        }
    }

    #[test]
    fn authentication_codes_of_the_standard() {
        let message = b"what do ya want for nothing?";
        let expected = "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843";
        assert_eq!(hexadecimal(&Mac::new(b"Jefe").authenticate(message)), expected);
        let expected = "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54";
        let message = b"Test Using Larger Than Block-Size Key - Hash Key First";
        assert_eq!(hexadecimal(&Mac::new(&[0xaa; 131]).authenticate(message)), expected);
    }

    #[test]
    fn lanes_of_any_length_equal_single_messages() {
        let bytes: Vec<u8> = (0..64 * 40).map(|index| (index * 7 + index / 61) as u8).collect();
        for round in 0..60 {
            let messages: [&[u8]; LANES] = from_fn(|lane| &bytes[lane..][..(round * (lane * 37 + 11)) % 2_400]);
            let mut states = [START; LANES];
            compress_all(&mut states, messages);
            for (state, message) in states.iter().zip(messages) {
                let rest = message.as_chunks::<64>().1;
                assert_eq!(digest(&finish(*state, rest, message.len() as u64)), hash(message));
            }
        }
    }
}
