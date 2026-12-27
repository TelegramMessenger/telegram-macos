mod bytes;
mod cards;
mod json;
mod links;
mod random;
mod records;

use random::Random;

const TEXTS: [&str; 34] = [
    "a",
    "text ",
    "Привет ",
    "漢字",
    "😀",
    "👨‍👩‍👧",
    "e\u{301}",
    "\u{301}",
    "\0",
    "\r\n",
    "\n",
    "\u{FFFC}",
    "\u{FFFC}",
    "\u{FFFC}\u{301}",
    "\u{FEFF}",
    "\u{202E}",
    "\u{2028}",
    "/",
    ":",
    "\\",
    "é",
    "🇰🇿",
    "\u{E0061}",
    "straße ",
    "\u{1F1F0}",
    "\u{200D}",
    "\u{37E}",
    "\u{1FEF}",
    "\"",
    "\u{7F}",
    "\u{85}",
    "\u{A0}",
    "한국",
    "\u{1100}\u{1161}",
];

type Make = fn(&mut Random) -> Vec<u8>;

const KINDS: [(u8, usize, Make); 18] = [
    (b'v', 12_000, cards::card),
    (b'c', 2_000, records::contact),
    (b't', 4_000, records::attributed),
    (b'i', 3_000, records::inline),
    (b'm', 3_000, records::markdown),
    (b'p', 1_000, records::page),
    (b'r', 1_500, records::raster),
    (b'n', 1_000, records::natural),
    (b'f', 1_000, records::favicon),
    (b'g', 1_000, records::picture),
    (b'w', 1_000, records::wallpaper),
    (b'x', 4_000, records::wallpaper_result),
    (b'j', 4_000, records::marks),
    (b's', 3_000, records::subject),
    (b'q', 1_500, records::request),
    (b'a', 1_500, records::reply),
    (b'd', 1_500, records::picture_to_crop),
    (b'l', 9_000, |random| links::link(random).into_bytes()),
];
const SMALL_KINDS: [(u8, usize, Make); 2] = [(b'y', 500, records::start_of_a_file), (b'k', 1_000, records::layout)];

pub struct Case {
    pub kind: u8,
    pub bytes: Vec<u8>,
}

fn text(random: &mut Random, most: usize) -> String {
    random.joined(&TEXTS, most)
}

pub fn cases(seed: u64, share: usize) -> impl Iterator<Item = Case> {
    let kinds = KINDS.iter().map(|&kind| (kind, true)).chain(SMALL_KINDS.iter().map(|&kind| (kind, false)));
    kinds.flat_map(move |((kind, count, make), may_be_damaged)| {
        let mut random = Random::new(seed * 256 + u64::from(kind));
        (0..count * share).map(move |_| {
            let mut bytes = make(&mut random);
            if may_be_damaged && random.one_in(4) {
                for _ in 0..1 + random.below(3) {
                    bytes::damage(&mut random, &mut bytes);
                }
            }
            Case { kind, bytes }
        })
    })
}

pub fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xCBF2_9CE4_8422_2325, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01B3))
}
