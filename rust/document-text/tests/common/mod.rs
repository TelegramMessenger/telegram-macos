use std::{env, fs, path::Path};

pub struct Random(u64);

impl Random {
    pub fn new(seed: u64) -> Self {
        Self(seed)
    }

    pub fn below(&mut self, limit: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0.wrapping_mul(0x2545_f491_4f6c_dd1d) >> 33) as usize % limit
    }

    pub fn pick<'a, T: ?Sized>(&mut self, items: &[&'a T]) -> &'a T {
        items[self.below(items.len())]
    }
}

pub type Case = (String, Vec<u8>);

pub fn compare(name: &str, cases: &[Case], answer: impl Fn(&str, &[u8]) -> Vec<u8>) {
    if let Ok(folder) = env::var("DOCUMENT_TEXT_CASES") {
        let part = |bytes: &[u8]| [&(bytes.len() as u32).to_le_bytes(), bytes].concat();
        let file: Vec<u8> =
            cases.iter().flat_map(|(mode, input)| [part(mode.as_bytes()), part(input)].concat()).collect();
        fs::write(Path::new(&folder).join(name), file).unwrap();
        return;
    }
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/answers").join(name);
    let expected = fs::read(path).unwrap();
    assert_eq!(expected.len(), cases.len() * 8);
    let wrong: Vec<_> = cases
        .iter()
        .zip(expected.chunks(8))
        .filter(|((mode, input), expected)| digest(&answer(mode, input)).to_le_bytes() != **expected)
        .map(|(case, _)| case)
        .collect();
    let shortest = wrong.iter().min_by_key(|case| case.1.len());
    assert!(
        wrong.is_empty(),
        "{} of {} differ from Swift, the shortest is {:?}",
        wrong.len(),
        cases.len(),
        shortest.map(|(mode, input)| (mode, String::from_utf8_lossy(input), input)),
    );
}

fn digest(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x0100_0000_01b3))
}
