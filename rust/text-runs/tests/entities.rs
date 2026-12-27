#![forbid(unsafe_code)]

use telegram_text_runs::entities::{Punctuation, Timecode, mentions, parse_timecode, timecodes};

#[test]
fn message_timecode_swift() {
    for line in include_str!("entities.txt").lines() {
        let fields: Vec<_> = line.split(';').collect();
        let punctuation = match fields[6] {
            "15" => Punctuation::Unicode15,
            "16" => Punctuation::Unicode16,
            _ => panic!("{line}"),
        };
        let text: Vec<u16> = fields[0].split_whitespace().map(|n| n.parse().unwrap()).collect();
        let duration = fields[1].parse().unwrap();
        let numbers = |s: &str| s.split_whitespace().map(|n| n.parse::<usize>().unwrap()).collect::<Vec<_>>();
        let ranges = |s| numbers(s).chunks(2).map(|p| p[0]..p[1]).collect::<Vec<_>>();
        let expected = numbers(fields[3])
            .chunks(3)
            .map(|p| Timecode { range: p[0]..p[1], seconds: p[2].try_into().unwrap() })
            .collect::<Vec<_>>();
        assert_eq!(timecodes(&text, &ranges(fields[2]), duration, punctuation), expected, "{line}");
        assert_eq!(mentions(&text, punctuation), ranges(fields[4]), "{line}");
        assert_eq!(parse_timecode(&text), fields[5].parse().ok(), "{line}");
    }
}

#[test]
fn long_components_and_unpaired_surrogates() {
    let mut text = vec![48; 100_000];
    text.extend([58, 53, 57]);
    assert_eq!(parse_timecode(&text), Some(59));
    let text = [0xd800, 48, 58, 51, 0xdfff, 64, 97];
    let invalid = [usize::MAX..usize::MAX, 2..2];
    assert_eq!(timecodes(&text, &invalid, 3.0, Punctuation::Unicode16), [Timecode { range: 1..4, seconds: 3 }]);
    assert_eq!(mentions(&text, Punctuation::Unicode16).as_slice(), std::slice::from_ref(&(5..7)));
}
