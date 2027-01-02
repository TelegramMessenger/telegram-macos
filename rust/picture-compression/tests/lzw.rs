#![forbid(unsafe_code)]

use telegram_picture_compression::{Codes, LzwReader};

fn expand(source: &[u8], size: usize, codes: Codes) -> Vec<u8> {
    LzwReader::new(source, codes, || false).read_all(size)
}

fn packed(codes: impl Iterator<Item = usize>, is_reversed: bool, grows_early: bool) -> Vec<u8> {
    let (mut bits, mut next, mut width) = (Vec::new(), 257, 9);
    for code in codes.chain([257]) {
        for place in 0..width {
            bits.push((code >> if is_reversed { place } else { width - 1 - place }) as u8 & 1);
        }
        (next, width) = if code == 256 { (257, 9) } else { (next + 1, width) };
        if next >= (1 << width) - usize::from(grows_early) && width < 12 {
            width += 1;
        }
    }
    let mut bytes = vec![0; bits.len().div_ceil(8)];
    for (index, bit) in bits.into_iter().enumerate() {
        bytes[index / 8] |= if is_reversed { bit << (index % 8) } else { bit << (7 - index % 8) };
    }
    bytes
}

#[test]
fn words_are_expanded() {
    let source = [0x80, 0x0b, 0x60, 0x50, 0x22, 0x0c, 0x0c, 0x85, 0x01];
    assert_eq!(expand(&source, 100, Codes::Early), [45, 45, 45, 45, 45, 65, 45, 45, 45, 66]);
    assert_eq!(expand(&source, 6, Codes::Early), [45, 45, 45, 45, 45, 65]);
    assert_eq!(expand(&source[..3], 100, Codes::Early), [45]);
    assert_eq!(expand(&[0xff, 0xff], 100, Codes::Early), []);
}

#[test]
fn codes_become_wider() {
    let values: Vec<usize> = (0..3000).map(|value| value * 7 % 256).collect();
    let expected: Vec<u8> = values.iter().map(|&value| value as u8).collect();
    for (is_reversed, grows_early, codes) in
        [(false, true, Codes::Early), (false, false, Codes::Late), (true, false, Codes::Reversed)]
    {
        let source = packed([256].into_iter().chain(values.iter().copied()), is_reversed, grows_early);
        assert!(expand(&source, 1 << 20, codes) == expected, "{is_reversed} {grows_early}");
    }
}

#[test]
fn long_words_stay_within_the_size() {
    let source = packed([256, 7].into_iter().chain(258..4095), false, true);
    assert!(expand(&source, 1 << 20, Codes::Early) == vec![7; 1 << 20]);
    let stopped = LzwReader::new(&source[..], Codes::Early, || true).read_all(1 << 20);
    assert!(stopped.len() <= 1 << 20);
}

#[test]
fn output_ends_at_its_largest_size() {
    let codes = [256, 7].into_iter().chain(258..4095).chain(std::iter::repeat_n(4094, 140_000));
    assert_eq!(expand(&packed(codes, false, true), usize::MAX, Codes::Early).len(), 512 << 20);
}

#[test]
fn a_stop_ends_the_output() {
    let source = packed([256, 7].into_iter().cycle().take(200_000), false, true);
    assert_eq!(expand(&source, 1 << 20, Codes::Early).len(), 100_000);
    let stopped = LzwReader::new(&source[..], Codes::Early, || true).read_all(1 << 20);
    assert!(stopped.len() < 100_000, "{}", stopped.len());
}
