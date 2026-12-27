mod answers;
#[allow(dead_code)]
mod corpus;

const HASHES: &[u8] = include_bytes!("swift.hashes");

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xCBF2_9CE4_8422_2325, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01B3))
}

#[test]
fn every_case_is_answered_as_by_swift() {
    let cases: Vec<_> = corpus::cases(1, 1).collect();
    assert_eq!(cases.len() * 4, HASHES.len());
    let is_same = |case: &corpus::Case, answer: &[u8; 4]| {
        (hash(&answers::answer(&case.message, case.has_filter)) as u32).to_le_bytes() == *answer
    };
    let different: Vec<_> = cases
        .iter()
        .zip(HASHES.as_chunks().0)
        .filter(|(case, answer)| !is_same(case, answer))
        .map(|(case, _)| case.message.escape_ascii().to_string())
        .collect();
    let shortest = different.iter().min_by_key(|case| case.len());
    assert!(different.is_empty(), "{} different, the shortest is {shortest:?}", different.len());
}
