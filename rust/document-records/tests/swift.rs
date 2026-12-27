mod answers;
mod corpus;

const HASHES: &[u8] = include_bytes!("swift.hashes");

#[test]
fn every_case_is_answered_as_by_swift() {
    let cases: Vec<_> = corpus::cases(1, 1).collect();
    assert_eq!(cases.len() * 4, HASHES.len());
    let is_same = |case: &corpus::Case, answer: &[u8; 4]| {
        (corpus::hash(&answers::answer(case.kind, &case.bytes)) as u32).to_le_bytes() == *answer
    };
    let different: Vec<_> = cases
        .iter()
        .zip(HASHES.as_chunks().0)
        .filter(|(case, answer)| !is_same(case, answer))
        .map(|(case, _)| (char::from(case.kind), case.bytes.escape_ascii().to_string()))
        .collect();
    let shortest = different.iter().min_by_key(|(_, case)| case.len());
    assert!(different.is_empty(), "{} different, the shortest is {shortest:?}", different.len());
}
