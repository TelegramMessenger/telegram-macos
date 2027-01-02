use std::sync::LazyLock;

pub(super) fn rc4(key: &[u8], bytes: &mut [u8]) {
    let mut state: [u8; 256] = std::array::from_fn(|i| i as u8);
    let mut j = 0;
    for i in 0..256 {
        j = (j + usize::from(state[i]) + usize::from(key[i % key.len()])) & 255;
        state.swap(i, j)
    }
    j = 0;
    for (index, x) in bytes.iter_mut().enumerate() {
        let i = (index + 1) & 255;
        j = (j + usize::from(state[i])) & 255;
        state.swap(i, j);
        *x ^= state[usize::from(state[i].wrapping_add(state[j]))]
    }
}

static SINES: LazyLock<[u32; 64]> =
    LazyLock::new(|| std::array::from_fn(|i| (((i + 1) as f64).sin().abs() * 4294967296.) as u32));
const TURNS: [u32; 16] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21];

pub(super) fn md5(parts: &[&[u8]]) -> [u8; 16] {
    let mut state = [0x67452301u32, 0xefcdab89, 0x98badcfe, 0x10325476];
    let size = parts.iter().map(|p| p.len()).sum::<usize>();
    let mut buffer = [0; 64];
    let mut filled = 0;
    for mut part in parts.iter().copied() {
        while !part.is_empty() {
            let take = part.len().min(64 - filled);
            buffer[filled..filled + take].copy_from_slice(&part[..take]);
            filled += take;
            part = &part[take..];
            if filled == 64 {
                md5_block(&mut state, &buffer);
                filled = 0
            }
        }
    }
    buffer[filled] = 128;
    buffer[filled + 1..].fill(0);
    if filled >= 56 {
        md5_block(&mut state, &buffer);
        buffer.fill(0)
    }
    buffer[56..].copy_from_slice(&(size as u64 * 8).to_le_bytes());
    md5_block(&mut state, &buffer);
    let mut out = [0; 16];
    out.copy_from_slice(state.map(u32::to_le_bytes).as_flattened());
    out
}

fn md5_block(state: &mut [u32; 4], block: &[u8; 64]) {
    let mut words = [0u32; 16];
    for (word, bytes) in words.iter_mut().zip(block.as_chunks::<4>().0) {
        *word = u32::from_le_bytes(*bytes);
    }
    let [mut a, mut b, mut c, mut d] = *state;
    let constants = &*SINES;
    // Four rounds of 16 steps; each has its own mixing function and order of words.
    macro_rules! round {
        ($round:literal, $mix:expr, $index:expr) => {
            for i in 0..16 {
                let sum = a
                    .wrapping_add($mix(b, c, d))
                    .wrapping_add(constants[$round * 16 + i])
                    .wrapping_add(words[$index(i)]);
                (a, d, c, b) = (d, c, b, b.wrapping_add(sum.rotate_left(TURNS[$round * 4 + i % 4])));
            }
        };
    }
    round!(0, |b: u32, c: u32, d: u32| b & c | !b & d, |i: usize| i);
    round!(1, |b: u32, c: u32, d: u32| d & b | !d & c, |i: usize| (5 * i + 1) % 16);
    round!(2, |b: u32, c: u32, d: u32| b ^ c ^ d, |i: usize| (3 * i + 5) % 16);
    round!(3, |b: u32, c: u32, d: u32| c ^ (b | !d), |i: usize| 7 * i % 16);
    for (word, value) in state.iter_mut().zip([a, b, c, d]) {
        *word = word.wrapping_add(value)
    }
}

const INITIAL: [u64; 8] = [
    0x6a09e667f3bcc908,
    0xbb67ae8584caa73b,
    0x3c6ef372fe94f82b,
    0xa54ff53a5f1d36f1,
    0x510e527fade682d1,
    0x9b05688c2b3e6c1f,
    0x1f83d9abfb41bd6b,
    0x5be0cd19137e2179,
];
const SHORT: [u64; 8] = [
    0xcbbb9d5dc1059ed8,
    0x629a292a367cd507,
    0x9159015a3070dd17,
    0x152fecd8f70e5939,
    0x67332667ffc00b31,
    0x8eb44a8768581511,
    0xdb0c2e0d64f98fa7,
    0x47b5481dbefa4fa4,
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

pub(super) fn sha256(data: &[u8]) -> [u8; 32] {
    let mut state = INITIAL.map(|x| (x >> 32) as u32);
    let (blocks, rest) = data.as_chunks::<64>();
    for block in blocks {
        compress256(&mut state, block);
    }
    let mut tail = [0; 128];
    tail[..rest.len()].copy_from_slice(rest);
    tail[rest.len()] = 128;
    let end = if rest.len() < 56 { 64 } else { 128 };
    tail[end - 8..end].copy_from_slice(&(data.len() as u64 * 8).to_be_bytes());
    for block in tail[..end].as_chunks::<64>().0 {
        compress256(&mut state, block);
    }
    let mut out = [0; 32];
    out.copy_from_slice(state.map(u32::to_be_bytes).as_flattened());
    out
}

fn compress256(state: &mut [u32; 8], block: &[u8; 64]) {
    let mut words: [u32; 16] = std::array::from_fn(|i| u32::from_be_bytes(block[i * 4..][..4].try_into().unwrap()));
    let mut mixed = *state;
    // Sixteen steps at a time, each group of words made from the group before it.
    for group in 0..4 {
        if group > 0 {
            expand256(&mut words);
        }
        let constants: [u32; 16] = std::array::from_fn(|i| (CONSTANTS[group * 16 + i] >> 32) as u32);
        rounds256(&mut mixed, &words, &constants);
    }
    for (word, mixed) in state.iter_mut().zip(mixed) {
        *word = word.wrapping_add(mixed);
    }
}

#[inline(always)]
fn expand256(words: &mut [u32; 16]) {
    macro_rules! expanded {
        ($($index:literal)*) => {
            $(let (early, late) = (words[($index + 1) % 16], words[($index + 14) % 16]);
            words[$index] = words[$index]
                .wrapping_add(early.rotate_right(7) ^ early.rotate_right(18) ^ early >> 3)
                .wrapping_add(words[($index + 9) % 16])
                .wrapping_add(late.rotate_right(17) ^ late.rotate_right(19) ^ late >> 10);)*
        };
    }
    expanded!(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15);
}

#[inline(always)]
fn rounds256(state: &mut [u32; 8], words: &[u32; 16], constants: &[u32; 16]) {
    // Step `$index` works on the state turned by `$index` places, so no value is moved.
    macro_rules! mixed {
        ($($index:literal)*) => {
            $(let [a, b, c, e, f, g, h] = [0, 1, 2, 4, 5, 6, 7].map(|letter| state[(letter + 16 - $index) % 8]);
            let first = h
                .wrapping_add(e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25))
                .wrapping_add((f ^ g) & e ^ g)
                .wrapping_add(words[$index])
                .wrapping_add(constants[$index]);
            let second = (a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22)).wrapping_add(a & b | c & (a | b));
            state[(19 - $index) % 8] = state[(19 - $index) % 8].wrapping_add(first);
            state[(23 - $index) % 8] = first.wrapping_add(second);)*
        };
    }
    mixed!(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15);
}

pub(super) fn sha512(data: &[u8], short: bool) -> [u8; 64] {
    let mut state = if short { SHORT } else { INITIAL };
    let (blocks, rest) = data.as_chunks::<128>();
    for block in blocks {
        compress512(&mut state, block);
    }
    let mut tail = [0; 256];
    tail[..rest.len()].copy_from_slice(rest);
    tail[rest.len()] = 128;
    let end = if rest.len() < 112 { 128 } else { 256 };
    tail[end - 8..end].copy_from_slice(&(data.len() as u64 * 8).to_be_bytes());
    for block in tail[..end].as_chunks::<128>().0 {
        compress512(&mut state, block);
    }
    let mut out = [0; 64];
    out.copy_from_slice(state.map(u64::to_be_bytes).as_flattened());
    out
}

fn compress512(state: &mut [u64; 8], block: &[u8; 128]) {
    let mut words: [u64; 16] = std::array::from_fn(|i| u64::from_be_bytes(block[i * 8..][..8].try_into().unwrap()));
    let mut mixed = *state;
    // Sixteen steps at a time, each group of words made from the group before it.
    for (group, constants) in CONSTANTS.as_chunks::<16>().0.iter().enumerate() {
        if group > 0 {
            expand512(&mut words);
        }
        rounds512(&mut mixed, &words, constants);
    }
    for (word, mixed) in state.iter_mut().zip(mixed) {
        *word = word.wrapping_add(mixed);
    }
}

#[inline(always)]
fn expand512(words: &mut [u64; 16]) {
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
fn rounds512(state: &mut [u64; 8], words: &[u64; 16], constants: &[u64; 16]) {
    // Step `$index` works on the state turned by `$index` places, so no value is moved.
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

#[cfg(test)]
mod tests {
    use super::md5;

    #[test]
    fn md5_gives_the_answers_of_rfc_1321_in_any_pieces() {
        let text = b"12345678901234567890123456789012345678901234567890123456789012345678901234567890";
        let cases: [(&[u8], &str); 4] = [
            (b"", "d41d8cd98f00b204e9800998ecf8427e"),
            (b"abc", "900150983cd24fb0d6963f7d28e17f72"),
            (b"message digest", "f96b697d7cb7938d525a2f31aaf161d0"),
            (text, "57edf4a22be3c955ac49da2e2107b67a"),
        ];
        for (input, answer) in cases {
            let hex = |digest: [u8; 16]| digest.iter().map(|byte| format!("{byte:02x}")).collect::<String>();
            assert_eq!(hex(md5(&[input])), answer);
            for cut in 0..input.len() {
                assert_eq!(hex(md5(&[&input[..cut], &input[cut..]])), answer);
            }
        }
    }
}

#[cfg(test)]
mod sha512_tests {
    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|byte| format!("{byte:02x}")).collect()
    }

    #[test]
    fn sha512_and_sha384_give_the_standard_answers_at_every_padding_length() {
        use super::sha512;
        let abc = b"abc";
        assert_eq!(
            hex(&sha512(abc, false)),
            "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
        );
        assert_eq!(
            hex(&sha512(b"", false)),
            "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e"
        );
        assert_eq!(
            hex(&sha512(abc, true)[..48]),
            "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed8086072ba1e7cc2358baeca134c825a7"
        );
        let data: Vec<u8> = (0..300).map(|i| (i * 37 + 11) as u8).collect();
        for (short, answer) in [
            (
                false,
                "54765194fdf17bd98b3f4cf87bfaf2330ef1e3c2a9713ddecedbc736f24764cb122a6ad8a33a89181685f0196c3461ffd32e3296ec20b0f5d5a6e0b1b130db66",
            ),
            (true, "d803e07c85eaa5f377be799457806adfc24db720a231dc2dc7570bcaa0e6bd2197f9af21d73efddb64328b2ba15c4ca9"),
        ] {
            let width = if short { 48 } else { 64 };
            let chain: Vec<u8> = (0..=300).flat_map(|n| sha512(&data[..n], short)[..width].to_vec()).collect();
            assert_eq!(hex(&sha512(&chain, short)[..width]), answer);
        }
    }
}

#[cfg(test)]
mod sha256_tests {
    use super::sha256;

    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|byte| format!("{byte:02x}")).collect()
    }

    #[test]
    fn sha256_gives_the_standard_answers_at_every_padding_length() {
        assert_eq!(hex(&sha256(b"abc")), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        assert_eq!(hex(&sha256(b"")), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
        let data: Vec<u8> = (0..300).map(|i| (i * 37 + 11) as u8).collect();
        let chain: Vec<u8> = (0..=300).flat_map(|n| sha256(&data[..n])).collect();
        assert_eq!(hex(&sha256(&chain)), "04fb0a96a55968fbda07295fecba14af486380896cc1d6946aa2da7478e5d0ba");
    }
}
