mod corpus;

use corpus::{cases, fingerprint};

#[test]
fn matches_recorded_swift_bytes_and_requested_input() {
    let mut lines = include_str!("swift.txt").lines();
    let (seed, count) = lines.next().unwrap().split_once(' ').unwrap();
    let (seed, count) = (seed.parse().unwrap(), count.parse().unwrap());
    let mut inputs = cases(seed, count).enumerate();
    let mut checked = 0;
    for line in lines {
        let mut words = line.split_ascii_whitespace();
        let index: usize = words.next().unwrap().parse().unwrap();
        let input = u64::from_str_radix(words.next().unwrap(), 16).unwrap();
        let answer = u64::from_str_radix(words.next().unwrap(), 16).unwrap();
        let (found, case) = inputs.find(|(found, _)| *found >= index).expect("a case from the recorded corpus");
        assert_eq!(found, index);
        assert_eq!(fingerprint(&case.bytes()), input, "input for case {index}");
        let output = case.answer();
        assert_eq!(fingerprint(&output), answer, "Swift output for case {index}");
        if index < 4 {
            let hex = words.next().expect("a full Swift answer");
            let bytes: Vec<_> = (0..hex.len())
                .step_by(2)
                .map(|offset| u8::from_str_radix(&hex[offset..offset + 2], 16).unwrap())
                .collect();
            assert_eq!(output, bytes, "full Swift output for case {index}");
        }
        assert!(words.next().is_none());
        checked += 1;
    }
    assert!(checked >= 1_000);
}
