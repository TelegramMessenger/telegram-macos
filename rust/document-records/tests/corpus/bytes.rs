use super::random::Random;

const WORDS: [u32; 12] = [0, 1, 2, 3, 255, 256, 65_535, 65_536, 1 << 20, i32::MAX as u32, 1 << 31, u32::MAX];
const NUMBERS: [f64; 19] = [
    0.0,
    -0.0,
    0.5,
    1.0,
    1.5,
    3.0,
    3.000_1,
    4.0,
    4096.0,
    4097.0,
    8192.0,
    8193.0,
    1e6,
    1e7,
    -1.0,
    f64::NAN,
    f64::INFINITY,
    f64::NEG_INFINITY,
    5e-324,
];
const ODD_VALUE: usize = 60;

pub struct Bytes<'a> {
    pub random: &'a mut Random,
    pub bytes: Vec<u8>,
}

impl<'a> Bytes<'a> {
    pub fn new(random: &'a mut Random, magic: &[u8]) -> Self {
        Self { random, bytes: magic.to_vec() }
    }

    pub fn raw(&mut self, bytes: &[u8]) {
        self.bytes.extend_from_slice(bytes);
    }

    pub fn word(&mut self, value: usize) {
        let value = if self.random.one_in(ODD_VALUE) { self.random.pick(&WORDS) } else { value as u32 };
        self.raw(&value.to_le_bytes());
    }

    pub fn exact_word(&mut self, value: usize) {
        self.raw(&(value as u32).to_le_bytes());
    }

    pub fn number(&mut self, value: f64) {
        let value = if self.random.one_in(ODD_VALUE) { self.random.pick(&NUMBERS) } else { value };
        self.raw(&value.to_le_bytes());
    }

    pub fn content(&mut self, value: &[u8]) {
        self.exact_word(value.len());
        self.raw(value);
    }

    pub fn string(&mut self, value: &str) {
        self.content(value.as_bytes());
    }

    pub fn optional(&mut self, value: Option<&str>) {
        self.word(value.is_some().into());
        value.iter().for_each(|value| self.string(value));
    }
}

pub fn damage(random: &mut Random, bytes: &mut Vec<u8>) {
    let count = bytes.len();
    let at = random.below(count + 1);
    let end = (at + random.below(9)).min(count);
    match random.below(6) {
        0 => bytes.truncate(at),
        1 => bytes.extend((0..random.below(9)).map(|_| random.below(256) as u8)),
        2 if at < count => bytes[at] = random.below(256) as u8,
        3 if at < count => bytes[at] ^= 1 << random.below(8),
        4 => drop(bytes.drain(at..end)),
        _ => drop(bytes.splice(at..at, bytes[at..end].to_vec()).count()),
    }
}
