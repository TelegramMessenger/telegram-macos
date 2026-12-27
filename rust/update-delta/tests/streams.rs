use update_delta::{BinaryPatch, Bzip2Decoder, Bzip2Error, PatchError};

const HELLO: &str =
    "425a6839314159265359c1c080e2000001410000100244a00030cd00c3462997177245385090c1c080e2";

fn hex(text: &str) -> Vec<u8> {
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).unwrap())
        .collect()
}

fn decode(bytes: &[u8], len: usize, piece: usize) -> Result<Vec<u8>, Bzip2Error> {
    let mut decoder = Bzip2Decoder::new(bytes)?;
    let mut out = vec![0; len];
    for part in out.chunks_mut(piece) {
        decoder.read_exact(part)?;
    }
    decoder.finish()?;
    Ok(out)
}

#[test]
fn reads_in_any_pieces() {
    for piece in 1..=6 {
        assert_eq!(decode(&hex(HELLO), 6, piece).unwrap(), b"hello\n");
    }
    let runs = hex(
        "425a6831314159265359be2c26430001d95100c000002030000008200030cd009aa989bb5c891b82aa2d762247c5dc914e14242f8b0990c0",
    );
    let mut expected = vec![b'a'; 240000];
    expected.extend(b"bbbb");
    assert_eq!(decode(&runs, expected.len(), 73).unwrap(), expected);
    let blocks = hex(
        "425a6831314159265359031a3915001be501003f8020005086004d540d309409a25026c9409c2502749409e2502612813e6282b24ca6b20634722a0037ca02007f004000a10c009aa81a61281344a04d9281384a04e92813c4a04c25027cc50564994d678f1538ac0059520400fe008001014a81a10c0624914d24914da4914e24914ea4914f24914c49229f177245385090e999d855",
    );
    assert_eq!(
        decode(&blocks, 280000, 8192).unwrap(),
        b"abcdefg".repeat(40000)
    );
    assert_eq!(
        decode(&hex("425a683917724538509000000000"), 0, 1).unwrap(),
        b""
    );
}

#[test]
fn damaged_bzip2() {
    let input = hex(HELLO);
    for n in 0..input.len() {
        assert!(decode(&input[..n], 6, 6).is_err());
    }
    for bit in 0..input.len() * 8 - 8 {
        let mut damaged = input.clone();
        damaged[bit / 8] ^= 0x80 >> (bit % 8);
        if let Ok(out) = decode(&damaged, 6, 6) {
            assert_eq!(out, b"hello\n", "{bit}");
        }
    }
    assert_eq!(decode(&input, 7, 1), Err(Bzip2Error::Truncated));
    assert_eq!(decode(&input, 5, 1), Err(Bzip2Error::Damaged));
    for level in [b'0', b':', 255] {
        assert!(Bzip2Decoder::new(&[66, 90, 104, level]).is_err())
    }
}

fn signed(n: i64) -> [u8; 8] {
    (n.unsigned_abs() | ((n < 0) as u64) << 63).to_le_bytes()
}

fn patch(size: i64, controls: &[[i64; 3]], difference: &[u8], extra: &[u8]) -> Vec<u8> {
    let mut bytes = b"BSDIFN40".to_vec();
    bytes.extend(signed(controls.len() as i64 * 24));
    bytes.extend(signed(difference.len() as i64));
    bytes.extend(signed(size));
    bytes.extend(controls.iter().flatten().flat_map(|&n| signed(n)));
    bytes.extend(difference);
    bytes.extend(extra);
    bytes
}

fn apply(bytes: &[u8], old: &[u8]) -> Vec<u8> {
    let mut output = Vec::new();
    BinaryPatch::new(bytes, 1 << 30)
        .unwrap()
        .apply(old, &mut output)
        .unwrap();
    output
}

#[test]
fn add_copy_and_seek() {
    let old = b"0123456789";
    let input = patch(9, &[[3, 2, 4], [4, 0, 0]], &[0, 0, 1, 0, 0, 0, 0], b"ab");
    assert_eq!(apply(&input, old), b"013ab789\0");
    assert_eq!(apply(&patch(0, &[], &[], &[]), old), b"");
    assert_eq!(
        apply(&patch(4, &[[0, 0, -2], [4, 0, 0]], &[0; 4], &[]), old),
        b"\0\x0001"
    );
    let control =
        hex("425a6839314159265359ffa32513000002600048000800200030cc0cf505ce2ee48a70a121ff464a26");
    let diff = hex("425a6839314159265359e4f296ae000000400038002000219819846177245385090e4f296ae0");
    let mut compressed = b"BSDIFF40".to_vec();
    compressed.extend(
        [control.len() as i64, diff.len() as i64, 3]
            .into_iter()
            .flat_map(signed),
    );
    compressed.extend(control);
    compressed.extend(diff);
    assert_eq!(apply(&compressed, old), b"135");
}

#[test]
fn patch_spanning_chunks() {
    let old: Vec<u8> = (0..3_000_000).map(|i| ((i * 31) >> 3) as u8).collect();
    let input = patch(3000005, &[[3000000, 5, 0]], &vec![1; old.len()], b"tail!");
    let mut expected: Vec<_> = old.iter().map(|v| v.wrapping_add(1)).collect();
    expected.extend(b"tail!");
    assert_eq!(apply(&input, &old), expected);
    assert!(matches!(
        BinaryPatch::new(&input, 3000005)
            .unwrap()
            .apply(&old, &mut [0; 1][..]),
        Err(PatchError::Write(_))
    ));
}

#[test]
fn patch_read_in_any_pieces() {
    let old = b"0123456789";
    let input = patch(
        9,
        &[[3, 2, 4], [0, 0, 0], [4, 0, 0]],
        &[0, 0, 1, 0, 0, 0, 0],
        b"ab",
    );
    let expected = apply(&input, old);
    for size in 1..=9 {
        let mut patch = BinaryPatch::owned(&input, 9).unwrap();
        let mut output = [0; 9];
        for part in output.chunks_mut(size) {
            patch.read(old, part).unwrap();
        }
        assert_eq!(output, expected.as_slice());
        assert!(patch.read(old, &mut []).is_ok());
        assert!(patch.read(old, &mut [0]).is_err());
    }
}

#[test]
fn damaged_patches() {
    let zeros = [0; 4096];
    let old = [7; 100];
    let mut invalid = vec![
        vec![],
        b"BSDIFF40".to_vec(),
        patch(64, &[[-16, 0, 0]], &zeros, &[]),
        patch(64, &[[8, -16, 0]], &zeros, &zeros),
        patch(16, &[[17, 0, 0]], &zeros, &[]),
        patch(16, &[[8, 9, 0]], &zeros, &zeros),
        patch(16, &[[8, 0, 0]], &zeros, &[]),
        patch(16, &[[1, 0, i64::MAX], [1, 0, 0]], &zeros, &[]),
        patch(16, &[[0, 0, -i64::MAX], [0, 0, -i64::MAX]], &zeros, &[]),
        patch(16, &[[16, 0, 0]], &[1], &[]),
        patch(-1, &[], &[], &[]),
        patch(101, &[[101, 0, 0]], &zeros, &[]),
    ];
    for (start, n) in [(8, i64::MAX), (16, i64::MAX), (8, -1)] {
        let mut bad = patch(16, &[[16, 0, 0]], &zeros, &[]);
        bad[start..start + 8].copy_from_slice(&signed(n));
        invalid.push(bad);
    }
    for (i, input) in invalid.iter().enumerate() {
        assert!(
            BinaryPatch::new(input, 100)
                .and_then(|p| p.apply(&old, std::io::sink()))
                .is_err(),
            "{i}"
        );
    }
    assert_eq!(old, [7; 100]);
}
