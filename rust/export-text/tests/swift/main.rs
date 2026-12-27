mod answers;
mod cases;

use answers::answer;
use cases::{Case, Source, every_letter, make};
use std::{env, fs};

const SEED: u64 = 0x4710;
const COUNT: usize = 6_000;

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xCBF2_9CE4_8422_2325, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01B3))
}

fn cases(seed: u64, count: usize) -> impl Iterator<Item = Case> {
    let mut source = Source::new(seed);
    every_letter().into_iter().chain((0..count).map(move |number| make(&mut source, number)))
}

#[test]
fn everything_is_written_as_in_swift() {
    let number = |name: &str| env::var(name).ok().and_then(|value| value.parse().ok());
    let seed = number("EXPORT_TEXT_SEED").unwrap_or(SEED);
    let count = number("EXPORT_TEXT_COUNT").map_or(COUNT, |count| count as usize);
    if let Ok(path) = env::var("EXPORT_TEXT_CASES") {
        let with_length = |case: Case| [&(case.0.len() as u64).to_le_bytes(), &case.0[..]].concat();
        return fs::write(path, cases(seed, count).flat_map(with_length).collect::<Vec<_>>()).unwrap();
    }
    let answers = env::var("EXPORT_TEXT_ANSWERS").map(|path| fs::read_to_string(path).unwrap());
    let answers = answers.unwrap_or_else(|_| include_str!("answers.txt").into());
    let mut expected = answers.lines();
    let mut wrong = Vec::new();
    for case in cases(seed, count) {
        let written = answer(&case);
        if expected.next() != Some(&format!("{:016x}", hash(&written))) {
            wrong.push((case.0, written));
        }
    }
    assert_eq!(expected.next(), None);
    let shortest = wrong.iter().min_by_key(|(case, _)| case.len());
    let shortest = shortest.map(|(case, written)| (String::from_utf8_lossy(case), String::from_utf8_lossy(written)));
    assert!(wrong.is_empty(), "{} differ from Swift, the shortest is {shortest:?}", wrong.len());
}
