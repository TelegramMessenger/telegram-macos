use telegram_caption_wire::{MAXIMUM_APPEND_SAMPLES, decode_samples, decode_samples_into_ne, encode_ne_samples_into, encode_samples};

fn decoded(data: &[u8]) -> Option<Vec<u32>> {
    let mut output = vec![0; data.len()];
    let filled = decode_samples_into_ne(data, &mut output);
    let samples: Vec<_> = output.as_chunks::<4>().0.iter().map(|bytes| u32::from_ne_bytes(*bytes)).collect();
    let listed = decode_samples(data).map(|samples| samples.iter().map(|sample| sample.to_bits()).collect::<Vec<_>>());
    assert_eq!(filled.then(|| samples.clone()), listed);
    listed
}

#[test]
fn samples_are_read_from_an_explicit_little_endian_fixture() {
    let rows: [(&str, [u8; 4], u32); 16] = [
        ("zero", [0x00, 0x00, 0x00, 0x00], 0x0000_0000),
        ("negative zero", [0x00, 0x00, 0x00, 0x80], 0x8000_0000),
        ("half", [0x00, 0x00, 0x00, 0x3f], 0x3f00_0000),
        ("negative three quarters", [0x00, 0x00, 0x40, 0xbf], 0xbf40_0000),
        ("one", [0x00, 0x00, 0x80, 0x3f], 0x3f80_0000),
        ("negative one", [0x00, 0x00, 0x80, 0xbf], 0xbf80_0000),
        ("smallest subnormal", [0x01, 0x00, 0x00, 0x00], 0x0000_0001),
        ("just above one", [0x01, 0x00, 0x80, 0x3f], 0x3f80_0000),
        ("just below negative one", [0x01, 0x00, 0x80, 0xbf], 0xbf80_0000),
        ("ten", [0x00, 0x00, 0x20, 0x41], 0x3f80_0000),
        ("lowest finite", [0xff, 0xff, 0x7f, 0xff], 0xbf80_0000),
        ("positive infinity", [0x00, 0x00, 0x80, 0x7f], 0x0000_0000),
        ("negative infinity", [0x00, 0x00, 0x80, 0xff], 0x0000_0000),
        ("quiet NaN", [0x00, 0x00, 0xc0, 0x7f], 0x0000_0000),
        ("signalling NaN", [0x01, 0x00, 0x80, 0x7f], 0x0000_0000),
        ("negative NaN", [0xff, 0xff, 0xff, 0xff], 0x0000_0000),
    ];
    for (name, bytes, expected) in rows {
        assert_eq!(decoded(&bytes), Some(vec![expected]), "{name}");
    }
    let all: Vec<u8> = rows.iter().flat_map(|row| row.1).collect();
    assert_eq!(decoded(&all), Some(rows.iter().map(|row| row.2).collect()));
}

#[test]
fn the_largest_append_gives_every_sample_and_one_more_is_rejected() {
    let body = (-0.75f32).to_le_bytes();
    let mut largest = body.repeat(MAXIMUM_APPEND_SAMPLES - 1);
    largest.extend_from_slice(&0.5f32.to_le_bytes());
    let mut expected = vec![(-0.75f32).to_bits(); MAXIMUM_APPEND_SAMPLES - 1];
    expected.push(0.5f32.to_bits());
    assert_eq!(decoded(&largest), Some(expected));
    assert_eq!(decoded(&[&largest[..], &body].concat()), None);
    for extra in 1..=3 {
        assert_eq!(decoded(&[&largest[..], &vec![0; extra]].concat()), None, "{extra}");
    }
}

const SPECIALS: [f32; 15] = [
    0.0,
    -0.0,
    1.0,
    -1.0,
    2.0,
    -2.0,
    0.5,
    f32::INFINITY,
    f32::NEG_INFINITY,
    f32::NAN,
    f32::from_bits(1),
    -f32::from_bits(1),
    f32::MAX,
    1.0000001,
    -0.99999994,
];

#[test]
fn samples_are_written_as_little_endian_floats() {
    let little_endian = |samples: &[f32]| samples.iter().flat_map(|sample| sample.to_le_bytes()).collect::<Vec<_>>();
    for (samples, expected) in [
        (&[][..], vec![]),
        (&SPECIALS, little_endian(&SPECIALS)),
        (&[1.0, -0.5], vec![0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0xbf]),
    ] {
        let native: Vec<u8> = samples.iter().flat_map(|sample| sample.to_ne_bytes()).collect();
        let mut output = vec![0; native.len()];
        assert!(encode_ne_samples_into(&native, &mut output));
        assert_eq!(output, expected);
        assert_eq!(encode_samples(samples), expected);
    }
    let whole = [0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x3f];
    assert_eq!(encode_samples(&[1.0, 0.5]), whole);
    assert_eq!(decode_samples(&whole), Some(vec![1.0, 0.5]));
    for extra in 1..=3 {
        let mut bad = whole.to_vec();
        bad.resize(whole.len() + extra, 0x3f);
        assert_eq!(decode_samples(&bad), None, "{extra}");
    }
}

#[test]
fn samples_are_clamped_and_bad_sizes_are_rejected() {
    let expected = [
        0x0000_0000, 0x8000_0000, 0x3f80_0000, 0xbf80_0000, 0x3f80_0000, 0xbf80_0000, 0x3f00_0000, 0x0000_0000,
        0x0000_0000, 0x0000_0000, 0x0000_0001, 0x8000_0001, 0x3f80_0000, 0x3f80_0000, 0xbf7f_ffff,
    ];
    assert_eq!(decoded(&encode_samples(&SPECIALS)), Some(expected.to_vec()));
    assert_eq!(decoded(&[]), Some(vec![]));
    let limit = 4 * MAXIMUM_APPEND_SAMPLES;
    for size in [1, 2, 3, 5, 7, limit + 1, limit + 4] {
        assert_eq!(decoded(&vec![0x3f; size]), None, "{size}");
    }
    assert_eq!(decoded(&vec![0x3e; limit]).map(|samples| samples.len()), Some(MAXIMUM_APPEND_SAMPLES));
}

#[test]
fn random_samples_give_the_recorded_digest() {
    let mut state = 11u32;
    let random: Vec<u8> = (0..4_000)
        .map(|_| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 24) as u8
        })
        .collect();
    let samples = decoded(&random).unwrap();
    assert_eq!(samples.len(), 1_000);
    let bytes: Vec<u8> = samples.iter().flat_map(|bits| bits.to_le_bytes()).collect();
    let digest: String = telegram_digests::Sha512::hash(&[&bytes]).iter().map(|byte| format!("{byte:02x}")).collect();
    assert_eq!(
        digest,
        concat!(
            "9e5cf5c85a2becdc4118b0830799f6148d29705713cd6c0667bd298c1eea0c00",
            "4dffac356859436dc2b82651ee8f88b8070a42cd7e5e7f3f8c12a084b4f867b3"
        )
    );
}
