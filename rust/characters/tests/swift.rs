use telegram_characters::{canonical, cluster_end, combining_class, joins_the_last, joins_the_next};

const LETTERS: u64 = 0xCBF2_63B8_1C4D_4E83;
const TEXTS: u64 = 0xCD29_3356_A4E8_0111;
const SIGNS: [u32; 42] = [
    0x0A, 0x0D, 0x20, 0x41, 0x65, 0xE9, 0x300, 0x301, 0x323, 0x327, 0x345, 0x5D0, 0x600, 0x903, 0x915, 0x937, 0x93C,
    0x94D, 0xE01, 0xE33, 0x1100, 0x1161, 0x11A8, 0x1E0B, 0x1EBF, 0x200C, 0x200D, 0x212B, 0x3042, 0x3099, 0xAC00,
    0xAC01, 0xFB1D, 0xFE0F, 0x1F1EE, 0x1F1F1, 0x1F3FD, 0x1F468, 0x1F469, 0x1F9D1, 0x2F800, 0xE0061,
];

struct Hash(u64);

impl Hash {
    fn new() -> Self {
        Self(0xCBF2_9CE4_8422_2325)
    }

    fn add(&mut self, bytes: &[u8]) {
        self.0 = bytes.iter().fold(self.0, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01B3));
    }
}

struct Random(u64);

impl Random {
    fn next(&mut self, count: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (self.0 >> 33) as usize % count
    }
}

#[test]
fn every_letter_has_the_answers_of_swift() {
    let mut hash = Hash::new();
    for character in '\0'..=char::MAX {
        hash.add(canonical(character.encode_utf8(&mut [0; 4])).as_bytes());
        hash.add(&[combining_class(character), joins_the_last(character).into(), joins_the_next(character).into()]);
    }
    assert_eq!(hash.0, LETTERS);
}

#[test]
fn texts_are_cut_and_decomposed_as_in_swift() {
    let (mut random, mut hash) = (Random(1), Hash::new());
    for _ in 0..200_000 {
        let count = random.next(8) + 1;
        let text: String = (0..count).filter_map(|_| char::from_u32(SIGNS[random.next(SIGNS.len())])).collect();
        hash.add(canonical(&text).as_bytes());
        let mut start = 0;
        while start < text.len() {
            let end = cluster_end(&text, start);
            hash.add(&[(end - start) as u8]);
            start = end;
        }
    }
    assert_eq!(hash.0, TEXTS);
}
