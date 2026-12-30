use crate::wipe::wipe;
use std::array::from_fn;
use std::ops::{BitAnd, BitXor, Not};

const LANES: usize = 8;
pub const BLOCK: usize = 16;
const BLOCKS: usize = LANES * 4;
const ROUNDS: usize = 14;

const GROUP: usize = BLOCKS * BLOCK;

type Row<const LANES: usize> = [[u16; LANES]; 8];
type State<const LANES: usize> = [Row<LANES>; 4];

pub struct Aes256 {
    round_keys: [State<1>; ROUNDS + 1],
}

impl Aes256 {
    pub fn new(key: &[u8; 32]) -> Self {
        let mut bytes = [0; (ROUNDS + 1) * BLOCK];
        bytes[..32].copy_from_slice(key);
        let mut constant = 1;
        for place in (32..bytes.len()).step_by(4) {
            let mut word = [bytes[place - 4], bytes[place - 3], bytes[place - 2], bytes[place - 1]];
            if place % 32 == 0 {
                word.rotate_left(1);
                word = substituted(word);
                word[0] ^= constant;
                constant <<= 1;
            } else if place % 32 == 16 {
                word = substituted(word);
            }
            for index in 0..4 {
                bytes[place + index] = bytes[place + index - 32] ^ word[index];
            }
        }
        let mut round_keys = [[[[0; 1]; 8]; 4]; ROUNDS + 1];
        for (key, bytes) in round_keys.iter_mut().zip(bytes.as_chunks::<BLOCK>().0) {
            *key = spread(&[*bytes; 4]);
        }
        wipe(&mut bytes);
        Self { round_keys }
    }

    pub fn apply(&self, nonce: [u8; 8], offset: u64, data: &mut [u8]) {
        self.apply_from(nonce, offset / GROUP as u64, (offset % GROUP as u64) as usize, data);
    }

    pub fn apply_counter(&self, counter: &[u8; BLOCK], data: &mut [u8]) {
        let [nonce, block] = [0, 8].map(|start| from_fn(|index| counter[start + index]));
        let block = u64::from_be_bytes(block);
        let skipped = (block % BLOCKS as u64) as usize * BLOCK;
        self.apply_from(nonce, block / BLOCKS as u64, skipped, data);
    }

    pub fn encrypt_chain(&self, vector: &[u8; BLOCK], data: &mut [[u8; BLOCK]]) {
        let mut keys = self.round_keys.map(|key| packed(&key));
        let mut previous = *vector;
        for block in data {
            let mut blocks = [[0; BLOCK]; 4];
            blocks[0] = from_fn(|index| block[index] ^ previous[index]);
            let mut planes = packed(&spread::<1>(&blocks));
            encrypt_block(&mut planes, &keys);
            let mut rows: State<1> = from_fn(|row| planes.map(|bits| [(bits >> (row * 16)) as u16]));
            let mut words = [0; BLOCK];
            gather(&mut rows, &mut words);
            previous = from_fn(|index| words[index / 4].to_le_bytes()[index % 4]);
            *block = previous;
        }
        wipe(keys.as_flattened_mut());
    }

    pub fn decrypt_chain(&self, vector: &[u8; BLOCK], data: &mut [[u8; BLOCK]]) {
        let (mut previous, mut plain) = (*vector, [0; GROUP / 4]);
        for part in data.chunks_mut(BLOCKS) {
            let mut blocks = [[0; BLOCK]; BLOCKS];
            blocks[..part.len()].copy_from_slice(part);
            let mut rows = spread(&blocks);
            self.decrypt(&mut rows);
            gather(&mut rows, &mut plain);
            for ((block, secret), words) in part.iter_mut().zip(blocks).zip(plain.as_chunks::<4>().0) {
                *block = from_fn(|index| words[index / 4].to_le_bytes()[index % 4] ^ previous[index]);
                previous = secret;
            }
        }
        wipe(&mut plain);
    }

    fn decrypt(&self, rows: &mut State<LANES>) {
        add_key(rows, &self.round_keys[ROUNDS]);
        for (round, key) in self.round_keys[..ROUNDS].iter().enumerate().rev() {
            unshift_and_restore(rows);
            add_key(rows, key);
            if round > 0 {
                unmix(rows);
            }
        }
    }

    fn apply_from(&self, nonce: [u8; 8], mut group: u64, mut skipped: usize, data: &mut [u8]) {
        let mut stream = [0; GROUP / 4];
        let mut rest = data;
        while !rest.is_empty() {
            self.fill(nonce, group, &mut stream);
            let (part, later) = rest.split_at_mut(rest.len().min(GROUP - skipped));
            combine(part, &stream, skipped);
            (rest, group, skipped) = (later, group.wrapping_add(1), 0);
        }
        wipe(&mut stream);
    }

    fn fill(&self, nonce: [u8; 8], group: u64, stream: &mut [u32; GROUP / 4]) {
        let mut counter = [0; BLOCK];
        counter[..8].copy_from_slice(&nonce);
        counter[8..].copy_from_slice(&group.wrapping_mul(BLOCKS as u64).to_be_bytes());
        let mut rows = spread::<1>(&[counter; 4]).map(|row| row.map(|[bits]| [bits; LANES]));
        for (plane, lanes) in rows[3].iter_mut().take(5).enumerate() {
            for (lane, bits) in lanes.iter_mut().enumerate() {
                *bits ^= match plane {
                    0 => 0xa000,
                    1 => 0xc000,
                    _ => ((lane >> (plane - 2) & 1) * 0xf000) as u16,
                };
            }
        }
        encrypt(&mut rows, &self.round_keys);
        gather(&mut rows, stream);
    }
}

impl Drop for Aes256 {
    fn drop(&mut self) {
        wipe(self.round_keys.as_flattened_mut().as_flattened_mut().as_flattened_mut());
    }
}

#[inline(always)]
fn encrypt(rows: &mut State<LANES>, keys: &[State<1>; ROUNDS + 1]) {
    add_key(rows, &keys[0]);
    for key in &keys[1..ROUNDS] {
        substitute_and_shift(rows);
        *rows = mixed(rows, key);
    }
    substitute_and_shift(rows);
    add_key(rows, &keys[ROUNDS]);
}

fn packed(rows: &State<1>) -> [u64; 8] {
    from_fn(|plane| (0..4).map(|row| u64::from(rows[row][plane][0]) << (row * 16)).sum())
}

fn encrypt_block(planes: &mut [u64; 8], keys: &[[u64; 8]; ROUNDS + 1]) {
    *planes = from_fn(|plane| planes[plane] ^ keys[0][plane]);
    for (round, key) in keys.iter().enumerate().skip(1) {
        substitute(planes);
        let shifted = planes.map(|bits| {
            let row = |row: u32| u64::from(((bits >> (row * 16)) as u16).rotate_right(row * 4)) << (row * 16);
            row(0) | row(1) | row(2) | row(3)
        });
        *planes =
            from_fn(|plane| key[plane] ^ if round < ROUNDS { mixed_plane(&shifted, plane) } else { shifted[plane] });
    }
}

#[inline(always)]
fn mixed_plane(planes: &[u64; 8], plane: usize) -> u64 {
    let sum = |plane: usize| planes[plane] ^ planes[plane].rotate_right(16);
    let lower = if plane == 0 { 0 } else { sum(plane - 1) };
    let high = if matches!(plane, 0 | 1 | 3 | 4) { sum(7) } else { 0 };
    lower ^ high ^ planes[plane].rotate_right(16) ^ sum(plane).rotate_right(32)
}

fn combine(data: &mut [u8], stream: &[u32; GROUP / 4], skipped: usize) {
    if skipped == 0 && data.len() == GROUP {
        for (bytes, key) in data.as_chunks_mut::<4>().0.iter_mut().zip(stream) {
            *bytes = (u32::from_ne_bytes(*bytes) ^ key.to_le()).to_ne_bytes();
        }
    } else {
        for (index, byte) in (skipped..).zip(data) {
            *byte ^= stream[index / 4].to_le_bytes()[index % 4];
        }
    }
}

fn substituted(word: [u8; 4]) -> [u8; 4] {
    let mut planes = from_fn(|index| word.get(index).copied().map_or(0, u16::from));
    transpose(&mut planes);
    substitute(&mut planes);
    transpose(&mut planes);
    from_fn(|index| planes[index] as u8)
}

#[inline(never)]
fn substitute_and_shift(rows: &mut State<LANES>) {
    let [first, second, third, fourth] = rows;
    in_every_lane(first, substitute);
    in_every_lane(second, |planes| {
        substitute(planes);
        shift::<4>(planes);
    });
    in_every_lane(third, |planes| {
        substitute(planes);
        shift::<8>(planes);
    });
    in_every_lane(fourth, |planes| {
        substitute(planes);
        shift::<12>(planes);
    });
}

#[inline(always)]
fn in_every_lane<const LANES: usize>(row: &mut Row<LANES>, change: impl Fn(&mut [u16; 8])) {
    for lane in 0..LANES {
        let mut planes = [0; 8];
        for plane in 0..8 {
            planes[plane] = row[plane][lane];
        }
        change(&mut planes);
        for plane in 0..8 {
            row[plane][lane] = planes[plane];
        }
    }
}

#[inline(always)]
fn shift<const BITS: u32>(planes: &mut [u16; 8]) {
    for plane in planes {
        *plane = plane.rotate_right(BITS);
    }
}

#[inline(never)]
fn mixed(rows: &State<LANES>, key: &State<1>) -> State<LANES> {
    let [a, b, c, d] = rows;
    let mut mixed = [[[0; LANES]; 8]; 4];
    mix_row(&mut mixed[0], [a, b, c, d], &key[0]);
    mix_row(&mut mixed[1], [b, c, d, a], &key[1]);
    mix_row(&mut mixed[2], [c, d, a, b], &key[2]);
    mix_row(&mut mixed[3], [d, a, b, c], &key[3]);
    mixed
}

#[inline(always)]
fn mix_row(mixed: &mut Row<LANES>, [own, next, third, fourth]: [&Row<LANES>; 4], key: &Row<1>) {
    for lane in 0..LANES {
        let high = own[7][lane] ^ next[7][lane];
        for plane in 0..8 {
            let lower = if plane == 0 { 0 } else { own[plane - 1][lane] ^ next[plane - 1][lane] };
            let reduced = if matches!(plane, 0 | 1 | 3 | 4) { lower ^ high } else { lower };
            let others = next[plane][lane] ^ third[plane][lane] ^ fourth[plane][lane];
            mixed[plane][lane] = reduced ^ others ^ key[plane][0];
        }
    }
}

fn add_key(rows: &mut State<LANES>, key: &State<1>) {
    for (lanes, [bits]) in rows.as_flattened_mut().iter_mut().zip(key.as_flattened()) {
        for lane in lanes {
            *lane ^= bits;
        }
    }
}

#[inline(never)]
fn unshift_and_restore(rows: &mut State<LANES>) {
    let [first, second, third, fourth] = rows;
    in_every_lane(first, restore);
    in_every_lane(second, |planes| {
        shift::<12>(planes);
        restore(planes);
    });
    in_every_lane(third, |planes| {
        shift::<8>(planes);
        restore(planes);
    });
    in_every_lane(fourth, |planes| {
        shift::<4>(planes);
        restore(planes);
    });
}

#[inline(always)]
fn restore(planes: &mut [u16; 8]) {
    undo_affine_map(planes);
    substitute(planes);
    undo_affine_map(planes);
}

#[inline(always)]
fn undo_affine_map(planes: &mut [u16; 8]) {
    let [a, b, c, d, e, f, g, h] = *planes;
    *planes = [!(c ^ f ^ h), d ^ g ^ a, !(e ^ h ^ b), f ^ a ^ c, g ^ b ^ d, h ^ c ^ e, a ^ d ^ f, b ^ e ^ g];
}

#[inline(never)]
fn unmix(rows: &mut State<LANES>) {
    for lane in 0..LANES {
        for row in 0..2 {
            let [a, b, c, d, e, f, g, h] = from_fn(|plane| rows[row][plane][lane] ^ rows[row + 2][plane][lane]);
            let quadrupled = [g, g ^ h, a ^ h, b ^ g, c ^ g ^ h, d ^ h, e, f];
            for (plane, bits) in quadrupled.into_iter().enumerate() {
                rows[row][plane][lane] ^= bits;
                rows[row + 2][plane][lane] ^= bits;
            }
        }
    }
    *rows = mixed(rows, &[[[0]; 8]; 4]);
}

#[inline(never)]
fn spread<const LANES: usize>(blocks: &[[u8; BLOCK]]) -> State<LANES> {
    let mut rows = [[[0; LANES]; 8]; 4];
    for (lane, blocks) in blocks.as_chunks::<4>().0.iter().enumerate() {
        for (row, planes) in rows.iter_mut().enumerate() {
            for (index, lanes) in planes.iter_mut().enumerate() {
                let [low, high] = [0, 8].map(|column| blocks[index % 4][column + index / 4 * 4 + row]);
                lanes[lane] = u16::from_le_bytes([low, high]);
            }
        }
    }
    for row in &mut rows {
        in_every_lane(row, transpose);
    }
    rows
}

#[inline(always)]
fn transpose(planes: &mut [u16; 8]) {
    let mut exchange = |low: usize, high: usize, mask: u16| {
        let (a, b, shift) = (planes[low], planes[high], high - low);
        planes[low] = a & mask | (b & mask) << shift;
        planes[high] = a >> shift & mask | b & !mask;
    };
    for low in [0, 2, 4, 6] {
        exchange(low, low + 1, 0x5555);
    }
    for low in [0, 1, 4, 5] {
        exchange(low, low + 2, 0x3333);
    }
    for low in 0..4 {
        exchange(low, low + 4, 0x0f0f);
    }
}

#[inline(never)]
fn gather<const LANES: usize>(rows: &mut State<LANES>, stream: &mut [u32]) {
    for row in rows.iter_mut() {
        in_every_lane(row, transpose);
    }
    let mut words = [[0; LANES]; 16];
    for index in 0..8 {
        for lane in 0..LANES {
            let [a, b, c, d] = [0, 1, 2, 3].map(|row| rows[row][index][lane]);
            let (low, high) = (a & 0xff | b << 8, c & 0xff | d << 8);
            words[index % 4 * 4 + index / 4][lane] = u32::from(low) | u32::from(high) << 16;
            let (low, high) = (a >> 8 | b & 0xff00, c >> 8 | d & 0xff00);
            words[index % 4 * 4 + index / 4 + 2][lane] = u32::from(low) | u32::from(high) << 16;
        }
    }
    for (lane, blocks) in stream.as_chunks_mut::<16>().0.iter_mut().enumerate() {
        for index in 0..16 {
            blocks[index] = words[index][lane];
        }
    }
}

#[inline(always)]
fn substitute<Word>(planes: &mut [Word; 8])
where
    Word: Copy + BitXor<Output = Word> + BitAnd<Output = Word> + Not<Output = Word>,
{
    let [x7, x6, x5, x4, x3, x2, x1, x0] = *planes;
    let y14 = x3 ^ x5;
    let y13 = x0 ^ x6;
    let y9 = x0 ^ x3;
    let y8 = x0 ^ x5;
    let t0 = x1 ^ x2;
    let y1 = t0 ^ x7;
    let y4 = y1 ^ x3;
    let y12 = y13 ^ y14;
    let y2 = y1 ^ x0;
    let y5 = y1 ^ x6;
    let y3 = y5 ^ y8;
    let t1 = x4 ^ y12;
    let y15 = t1 ^ x5;
    let y20 = t1 ^ x1;
    let y6 = y15 ^ x7;
    let y10 = y15 ^ t0;
    let y11 = y20 ^ y9;
    let y7 = x7 ^ y11;
    let y17 = y10 ^ y11;
    let y19 = y10 ^ y8;
    let y16 = t0 ^ y11;
    let y21 = y13 ^ y16;
    let y18 = x0 ^ y16;

    let t2 = y12 & y15;
    let t4 = y3 & y6 ^ t2;
    let t6 = y4 & x7 ^ t2;
    let t7 = y13 & y16;
    let t9 = y5 & y1 ^ t7;
    let t11 = y2 & y7 ^ t7;
    let t12 = y9 & y11;
    let t14 = y14 & y17 ^ t12;
    let t16 = y8 & y10 ^ t12;
    let t21 = t4 ^ t14 ^ y20;
    let t22 = t6 ^ t16 ^ y19;
    let t23 = t9 ^ t14 ^ y21;
    let t24 = t11 ^ t16 ^ y18;
    let t25 = t21 ^ t22;
    let t26 = t21 & t23;
    let t27 = t24 ^ t26;
    let t29 = t25 & t27 ^ t22;
    let t33 = (t22 ^ t26) & (t23 ^ t24) ^ t24;
    let t36 = t24 & (t27 ^ t33);
    let t37 = t36 ^ t23 ^ t33;
    let t40 = t25 ^ t29 & (t27 ^ t36);
    let t41 = t40 ^ t37;
    let t42 = t29 ^ t33;
    let t43 = t29 ^ t40;
    let t44 = t33 ^ t37;
    let t45 = t42 ^ t41;

    let z0 = t44 & y15;
    let z1 = t37 & y6;
    let z2 = t33 & x7;
    let z3 = t43 & y16;
    let z4 = t40 & y1;
    let z5 = t29 & y7;
    let z6 = t42 & y11;
    let z7 = t45 & y17;
    let z8 = t41 & y10;
    let z9 = t44 & y12;
    let z10 = t37 & y3;
    let z11 = t33 & y4;
    let z12 = t43 & y13;
    let z13 = t40 & y5;
    let z14 = t29 & y2;
    let z15 = t42 & y9;
    let z16 = t45 & y14;
    let z17 = t41 & y8;

    let t46 = z15 ^ z16;
    let t48 = z5 ^ z13;
    let t53 = z0 ^ z3;
    let t57 = z2 ^ z12 ^ t53;
    let t58 = z4 ^ t46;
    let t59 = z3 ^ z6 ^ z7;
    let t62 = z7 ^ z8 ^ t58;
    let t63 = z9 ^ z10 ^ t58;
    let t64 = z4 ^ t59;
    let t65 = z14 ^ t57 ^ t62;
    let t66 = z1 ^ t63;
    let s3 = t53 ^ t66;
    *planes = [
        t48 ^ !(t46 ^ t57),
        z12 ^ t48 ^ !t62,
        z10 ^ z11 ^ t65,
        z2 ^ z5 ^ t66,
        s3,
        z16 ^ z17 ^ !(t64 ^ t65),
        t64 ^ !s3,
        t59 ^ t63,
    ];
}

#[cfg(test)]
mod tests {
    use super::{
        Aes256, BLOCKS, GROUP, LANES, State, gather, mixed, restore, spread, substitute, substitute_and_shift, unmix,
        unshift_and_restore,
    };
    use std::array::from_fn;

    fn hexadecimal(bytes: &[u8]) -> String {
        bytes.iter().map(|byte| format!("{byte:02x}")).collect()
    }

    fn bytes<const COUNT: usize>(digits: &str) -> [u8; COUNT] {
        from_fn(|place| u8::from_str_radix(&digits[place * 2..][..2], 16).expect("a digit"))
    }

    #[test]
    fn blocks_of_the_standards() {
        for (key, block, expected) in [
            (
                "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
                "00112233445566778899aabbccddeeff",
                "8ea2b7ca516745bfeafc49904b496089",
            ),
            (
                "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4",
                "f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff",
                "0bdf7df1591716335e9a8b15c860c502",
            ),
        ] {
            let counter = u64::from_be_bytes(bytes(&block[16..]));
            let mut stream = [0; GROUP / 4];
            Aes256::new(&bytes(key)).fill(bytes(block), counter / BLOCKS as u64, &mut stream);
            let words = &stream[(counter % BLOCKS as u64) as usize * 4..][..4];
            assert_eq!(hexadecimal(&words.iter().flat_map(|word| word.to_le_bytes()).collect::<Vec<_>>()), expected);
        }
    }

    #[test]
    fn pieces_equal_the_whole() {
        let cipher = Aes256::new(&from_fn(|byte| byte as u8));
        let mut whole = vec![0x55; GROUP * 3 + 77];
        cipher.apply([1; 8], 0, &mut whole);
        for start in [0, 1, 15, 16, 17, GROUP - 1, GROUP, GROUP + 1, GROUP * 3] {
            for end in [start, start + 1, start + 40, whole.len()] {
                let mut part = vec![0x55; end - start];
                cipher.apply([1; 8], start as u64, &mut part);
                assert_eq!(part, whole[start..end]);
            }
        }
    }

    #[test]
    fn substitution_matches_its_definition() {
        let multiplied = |mut left: u8, right: u8| {
            (0..8).fold(0, |product, bit| {
                let sum = if right >> bit & 1 == 1 { product ^ left } else { product };
                left = left << 1 ^ if left >> 7 == 1 { 0x1b } else { 0 };
                sum
            })
        };
        for byte in 0..=255 {
            let inverse = (1..=255).find(|&other| multiplied(byte, other) == 1).unwrap_or(0u8);
            let expected = (0..5).fold(0x63, |sum, bits| sum ^ inverse.rotate_left(bits));
            let mut planes: [u16; 8] = from_fn(|plane| u16::from(byte >> plane & 1));
            let read = |planes: [u16; 8]| (0..8).fold(0, |byte, plane| byte | ((planes[plane] & 1) as u8) << plane);
            substitute(&mut planes);
            assert_eq!(read(planes), expected);
            restore(&mut planes);
            assert_eq!(read(planes), byte);
        }
    }

    #[test]
    fn every_step_of_a_round_is_undone() {
        let blocks: Vec<[u8; 16]> =
            (0..BLOCKS).map(|block| from_fn(|byte| ((block * 16 + byte) * 37 + 13) as u8)).collect();
        let start: State<LANES> = spread(&blocks);
        let mut rows = start;
        substitute_and_shift(&mut rows);
        assert_ne!(rows, start);
        unshift_and_restore(&mut rows);
        assert_eq!(rows, start);
        let mut rows = mixed(&start, &[[[0]; 8]; 4]);
        assert_ne!(rows, start);
        unmix(&mut rows);
        assert_eq!(rows, start);
        let (mut rows, mut words) = (start, [0; GROUP / 4]);
        gather(&mut rows, &mut words);
        assert!(words.iter().flat_map(|word| word.to_le_bytes()).eq(blocks.into_iter().flatten()));
    }
}
