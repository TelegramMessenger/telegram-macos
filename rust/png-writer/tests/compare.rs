mod cases;
use telegram_png_writer::{compress, encode, encode_with_workers};

#[test]
fn worker_counts_preserve_the_stream() {
    for (width, height, pattern) in [(512, 512, 1), (1031, 257, 11), (4096, 65, 7)] {
        let case = cases::Case::new(width, height, true, pattern);
        let rgba = case.pixels();
        let write = |count| encode_with_workers(width, height, &rgba, true, count).expect("valid image");
        let serial = write(1);
        for count in [2, 3, usize::MAX] {
            assert!(serial == write(count), "different stream for {case:?}, {count} workers");
        }
    }
}

fn digest(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |value, &v| (value ^ u64::from(v)).wrapping_mul(0x100_0000_01b3))
}

#[test]
fn swift_deflate_block_boundaries() {
    let bytes: Vec<_> = (0..131071).map(|i| ((i % 32768) * 37 + i % 127) as u8).collect();
    for (n, compressed, stored) in [
        (0, 0x7b0d1697cc314eec, 0x7b0d1697cc314eec),
        (1, 0x40042be179c56ffd, 0x40042be179c56ffd),
        (65535, 0x854c74ff245b9178, 0xc40b1806fa56493e),
        (65536, 0x4876e4717a78da5e, 0x7e55755dfe96f6d1),
        (131070, 0xa7e1a77af83fc1f9, 0xf27b421e46716b0b),
        (131071, 0x879aad09a0b1e830, 0x9e95f8128549c2b8),
    ] {
        for (stores, expected) in [(false, compressed), (true, stored)] {
            let zlib = compress(&bytes[..n], stores, false).unwrap();
            assert_eq!(digest(&zlib), expected, "size {n}, stored {stores}");
            assert_eq!(compress(&bytes[..n], stores, true).unwrap(), &zlib[2..zlib.len() - 4]);
        }
    }
}

#[test]
fn swift_files() {
    let cases = cases::corpus();
    let (records, tail) = include_bytes!("swift.bin").as_chunks::<12>();
    assert!(tail.is_empty());
    assert_eq!(records.len(), cases.len());
    for (i, (case, record)) in cases.iter().zip(records).enumerate() {
        let file = case.write(&case.pixels());
        let n = u32::from_le_bytes(record[..4].try_into().expect("length")) as usize;
        let hash = u64::from_le_bytes(record[4..].try_into().expect("digest"));
        assert_eq!(file.is_some(), n != 0, "case {i} {case:?}");
        let bytes = file.unwrap_or_default();
        assert_eq!((bytes.len(), digest(&bytes)), (n, hash), "case {i} {case:?}");
        let expected: &[u8] = match i {
            0 => include_bytes!("pixel.png"),
            1 => include_bytes!("alpha.png"),
            2 => include_bytes!("ramp.png"),
            3 => include_bytes!("repeat.png"),
            _ => continue,
        };
        assert_eq!(bytes, expected);
    }
}

#[test]
fn swift_export_digests() {
    let expected = [
        0xf862_e591_0ec4_fa13,
        0xf862_e591_0ec4_fa13,
        0x361f_66bb_529f_b2b3,
        0x361f_66bb_529f_b2b3,
        0xdb4f_47b7_6a76_71ea,
        0xdb4f_47b7_6a76_71ea,
        0x8bb5_b373_8a23_6ef9,
        0x79fd_0483_3d15_8691,
        0x4d55_b79c_60e2_34df,
        0xa164_bd66_d0c5_b10b,
        0x4b51_7b23_50e7_5d66,
        0x9f22_8ef1_6e34_10b9,
        0xb655_a629_c634_e0e7,
        0x5649_9ca2_cd99_c0a4,
        0xe5d8_4284_2205_7fc9,
        0xd54e_7370_a061_6601,
        0x26bc_d6a7_407e_51ad,
        0x1c4b_065e_59dd_0971,
        0x248a_5efe_70f5_8236,
        0x905d_b6fe_abf3_dc7a,
        0xd49e_12cd_8c30_186a,
        0x10cf_58e2_8f9c_d9e9,
        0x4322_a472_2c1c_d855,
        0x4e27_bb5c_4518_6c70,
    ];
    let mut hashes = Vec::new();
    let mut state = 1u32;
    let mut next = || {
        state = state.wrapping_mul(1664525).wrapping_add(1013904223);
        (state >> 24) as u8
    };
    for (w, h) in [(1, 1), (97, 61), (640, 200), (5461, 3)] {
        let n = w * h * 4;
        let noise: Vec<_> = (0..n).map(|_| next()).collect();
        let opaque = (0..n)
            .map(|i| {
                let value = (next() % 4).wrapping_add((i / 4 % w / 3) as u8);
                if i % 4 == 3 { 255 } else { value }
            })
            .collect();
        let repeats = (0..n).map(|i| ((i / 4 % 37) * (i / 4 / w / 5) + 128) as u8).collect();
        for pixels in [noise, opaque, repeats] {
            for compressed in [true, false] {
                hashes.push(digest(&encode(w, h, &pixels, compressed).expect("valid picture")));
            }
        }
    }
    assert_eq!(hashes, expected);
}

#[test]
fn flat_noise_and_stored() {
    let flat = cases::Case::new(512, 512, true, 0);
    let noise = cases::Case::new(512, 512, true, 1);
    let n = 512 * 512 * 4;
    assert!(flat.write(&flat.pixels()).expect("flat").len() < n / 300);
    assert!(noise.write(&noise.pixels()).expect("noise").len() < n);
    let picture = cases::Case::new(300, 70, false, 2);
    let rgba = picture.pixels();
    let file = picture.write(&rgba).expect("stored");
    assert!(file.len() > rgba.len());
    let mut rest = &file[43..];
    let mut rows = Vec::new();
    loop {
        let last = rest[0];
        assert!(last <= 1);
        let n = u16::from_le_bytes([rest[1], rest[2]]);
        assert_eq!(n, !u16::from_le_bytes([rest[3], rest[4]]));
        rows.extend_from_slice(&rest[5..5 + n as usize]);
        rest = &rest[5 + n as usize..];
        if last == 1 {
            break;
        }
    }
    assert_eq!(rows.len(), 70 * 1201);
    for (row, pixels) in rows.as_chunks::<1201>().0.iter().zip(rgba.as_chunks::<1200>().0) {
        assert_eq!(row[0], 0);
        assert_eq!(&row[1..], pixels);
    }
}
