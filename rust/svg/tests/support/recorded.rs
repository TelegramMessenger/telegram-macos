const ANGLES: u64 = 0x4D7C_7701_67F4_5BB1;

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xCBF2_9CE4_8422_2325, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01B3))
}

fn angles_are_rounded_as_for_the_swift_version() -> bool {
    let values = (0..4096).map(|index| index as f32 / 512.0 - 4.0);
    let results = values.flat_map(|value| [value.sin(), value.cos(), value.tan(), (value / 4.0).acos()]);
    hash(&results.flat_map(f32::to_le_bytes).collect::<Vec<u8>>()) == ANGLES
}

pub fn compare<Case>(
    answers: &str,
    groups: Vec<(&str, Vec<Case>)>,
    uses_angles: impl Fn(&Case) -> bool,
    answer: impl Fn(&Case) -> Vec<u8>,
) -> usize {
    let answers: Vec<u64> =
        answers.split_whitespace().map(|answer| u64::from_str_radix(answer, 16).expect("a hash")).collect();
    assert_eq!(groups.iter().map(|(_, cases)| cases.len()).sum::<usize>(), answers.len());
    let has_angles = angles_are_rounded_as_for_the_swift_version();
    let cases = groups.iter().flat_map(|(name, cases)| cases.iter().enumerate().map(move |case| (name, case)));
    let mut compared = 0;
    let mut different = Vec::new();
    for ((name, (index, case)), expected) in cases.zip(answers) {
        if !has_angles && uses_angles(case) {
            continue;
        }
        compared += 1;
        if hash(&answer(case)) != expected {
            different.push(format!("{name} {index}"));
        }
    }
    assert!(different.is_empty(), "{} of {compared} are different: {different:?}", different.len());
    println!("{compared} answers are the same, angles compared: {has_angles}");
    compared
}
