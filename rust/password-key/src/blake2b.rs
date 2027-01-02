use crate::{Error, clear};

const INITIAL: [u64; 8] = [
    0x6a09_e667_f3bc_c908,
    0xbb67_ae85_84ca_a73b,
    0x3c6e_f372_fe94_f82b,
    0xa54f_f53a_5f1d_36f1,
    0x510e_527f_ade6_82d1,
    0x9b05_688c_2b3e_6c1f,
    0x1f83_d9ab_fb41_bd6b,
    0x5be0_cd19_137e_2179,
];
pub fn blake2b(parts: &[&[u8]], output: &mut [u8]) -> Result<(), Error> {
    if !(1..=64).contains(&output.len()) {
        return Err(Error::DigestLength);
    }
    digest(parts, output);
    Ok(())
}

pub(crate) fn digest(parts: &[&[u8]], output: &mut [u8]) {
    let mut state = INITIAL;
    state[0] ^= 0x0101_0000 ^ output.len() as u64;
    let mut block = [0; 128];
    let mut used = 0;
    let mut total = 0u128;
    for &bytes in parts {
        let mut part = bytes;
        while !part.is_empty() {
            if used == block.len() {
                compress(&mut state, &block, total, false);
                used = 0;
            }
            let take = part.len().min(block.len() - used);
            block[used..used + take].copy_from_slice(&part[..take]);
            used += take;
            total += take as u128;
            part = &part[take..];
        }
    }
    block[used..].fill(0);
    compress(&mut state, &block, total, true);
    for (bytes, word) in output.chunks_mut(8).zip(&state) {
        bytes.copy_from_slice(&word.to_le_bytes()[..bytes.len()]);
    }
    clear(&mut block, 0);
    clear(&mut state, 0);
}

#[inline(always)]
fn g(v: &mut [u64; 16], a: usize, b: usize, c: usize, d: usize, x: u64, y: u64) {
    v[a] = v[a].wrapping_add(v[b]).wrapping_add(x);
    v[d] = (v[d] ^ v[a]).rotate_right(32);
    v[c] = v[c].wrapping_add(v[d]);
    v[b] = (v[b] ^ v[c]).rotate_right(24);
    v[a] = v[a].wrapping_add(v[b]).wrapping_add(y);
    v[d] = (v[d] ^ v[a]).rotate_right(16);
    v[c] = v[c].wrapping_add(v[d]);
    v[b] = (v[b] ^ v[c]).rotate_right(63);
}

#[inline(always)]
fn round(v: &mut [u64; 16], m: &[u64; 16], s: [usize; 16]) {
    g(v, 0, 4, 8, 12, m[s[0]], m[s[1]]);
    g(v, 1, 5, 9, 13, m[s[2]], m[s[3]]);
    g(v, 2, 6, 10, 14, m[s[4]], m[s[5]]);
    g(v, 3, 7, 11, 15, m[s[6]], m[s[7]]);
    g(v, 0, 5, 10, 15, m[s[8]], m[s[9]]);
    g(v, 1, 6, 11, 12, m[s[10]], m[s[11]]);
    g(v, 2, 7, 8, 13, m[s[12]], m[s[13]]);
    g(v, 3, 4, 9, 14, m[s[14]], m[s[15]]);
}

fn compress(state: &mut [u64; 8], block: &[u8; 128], total: u128, last: bool) {
    let message = block.as_chunks::<8>().0;
    let mut words = [0; 16];
    for (word, bytes) in words.iter_mut().zip(message) {
        *word = u64::from_le_bytes(*bytes);
    }
    let mut work = [0; 16];
    work[..8].copy_from_slice(state);
    work[8..].copy_from_slice(&INITIAL);
    work[12] ^= total as u64;
    work[13] ^= (total >> 64) as u64;
    if last {
        work[14] = !work[14];
    }
    round(&mut work, &words, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]);
    round(&mut work, &words, [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3]);
    round(&mut work, &words, [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4]);
    round(&mut work, &words, [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8]);
    round(&mut work, &words, [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13]);
    round(&mut work, &words, [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9]);
    round(&mut work, &words, [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11]);
    round(&mut work, &words, [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10]);
    round(&mut work, &words, [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5]);
    round(&mut work, &words, [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]);
    round(&mut work, &words, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]);
    round(&mut work, &words, [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3]);
    for i in 0..8 {
        state[i] ^= work[i] ^ work[i + 8];
    }
    clear(&mut words, 0);
    clear(&mut work, 0);
}
