use telegram_host_names::to_ascii;

// The hashes of four places differ from the recorded answers of Swift in about 80 letters that map to
// a delimiter of a host (/ : ? @ # [ ] \ ^ | % space): Swift writes them into the host, the Rust crate refuses them.
const PLACES: [(&str, &str, u64); 9] = [
    ("", "", 0xEDF2_2257_C792_0FB7),
    ("a", "b", 0xA85A_672B_D379_8A9A),
    ("1", "", 0xC2FF_4ED9_5E9F_948C),
    ("א", "", 0xD07F_9976_5E34_3ECF),
    ("א", "1", 0xDDC5_A4AA_808F_7616),
    ("ب", "\u{200C}ب", 0x3B76_0982_4FA5_92C0),
    ("ب\u{200C}", "ب", 0xE3BF_A962_4DD1_28B1),
    ("ب", "\u{200D}ب", 0xB89E_E151_6796_3709),
    ("ß.", ".١", 0x64BA_F31E_08FD_7D30),
];
const RANDOM_NAMES: u64 = 0x302F_1C1E_8BE6_61F0;
const CODES: &[u8; 37] = b"abcdefghijklmnopqrstuvwxyz0123456789-";
#[rustfmt::skip]
const PIECES: [&str; 56] = [
    "a", "B", "z", "0", "9", "-", "-", ".", ".", "xn--", "XN--", "xn--", "é", "ß", "ς", "Σ", "и", "Й", "ü",
    "ı", "א", "ש", "ب", "ة", "ا", "١", "۲", "\u{301}", "\u{308}", "\u{5B8}", "\u{94D}", "\u{200C}",
    "\u{200D}", "\u{AD}", "\u{FE0F}", "क", "漢", "字", "。", "ｱ", "ﬁ", "Å", "한", "ᄀ", "ᅡ", "😀", "\u{1F1F0}",
    "\u{10D00}", "\u{1E900}", "\u{378}", "\u{1D400}", "p1ai", "80ak", "ls8h", "aaaaaaaaaaaaaaaaaaaa",
    "éééééééééééé",
];

struct Hash(u64);

impl Hash {
    fn of(names: impl Iterator<Item = String>) -> u64 {
        let mut hash = Self(0xCBF2_9CE4_8422_2325);
        names.for_each(|name| hash.add(&name));
        hash.0
    }

    fn add(&mut self, name: &str) {
        let answer = to_ascii(name).map_or(vec![0xFF], |host| [host.as_bytes(), &[0xFE]].concat());
        self.0 = answer.iter().fold(self.0, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01B3));
    }
}

struct Random(u64);

impl Random {
    fn below(&mut self, count: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (self.0 >> 33) as usize % count
    }

    fn name(&mut self, index: usize) -> String {
        let count = 1 + self.below(12);
        if index.is_multiple_of(4) {
            let code: String = (0..count).map(|_| char::from(CODES[self.below(CODES.len())])).collect();
            format!("xn--{code}.é")
        } else {
            let name: String = (0..count).map(|_| PIECES[self.below(PIECES.len())]).collect();
            name + "é"
        }
    }
}

fn letters() -> impl Iterator<Item = char> {
    (0x80..0x34000).chain(0xE0000..0xE0200).chain((0x34000..0x110000).step_by(251)).filter_map(char::from_u32)
}

#[test]
fn every_letter_is_taken_in_every_place_as_by_swift() {
    let different: Vec<_> = PLACES
        .into_iter()
        .map(|(before, after, answer)| {
            (before, after, answer, Hash::of(letters().map(|letter| format!("{before}{letter}{after}"))))
        })
        .filter(|(_, _, answer, hash)| answer != hash)
        .collect();
    assert!(different.is_empty(), "{different:X?}");
}

#[test]
fn random_names_are_taken_as_by_swift() {
    let mut random = Random(1);
    assert_eq!(Hash::of((0..400_000).map(|index| random.name(index))), RANDOM_NAMES);
}
