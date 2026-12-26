#![forbid(unsafe_code)]

use telegram_sticker_colors::{MAXIMUM_JSON_SIZE, Options, prepare_lottie_input};

const GZIP: &[u8] = &[0x1f, 0x8b];

#[test]
fn validate_before_inflation() {
    let defaults = Options::default();
    assert_eq!(defaults.maximum_output_size, 8 * 1024 * 1024);
    for options in [
        Options { maximum_output_size: 0, ..defaults },
        Options { maximum_output_size: MAXIMUM_JSON_SIZE + 1, ..defaults },
        Options { fitz_modifier: Some(-1), ..defaults },
        Options { fitz_modifier: Some(5), color: Some([0.0; 3]), ..defaults },
        Options { color: Some([0.0, -0.1, 0.0]), ..defaults },
        Options { color: Some([1.1, 0.0, 0.0]), ..defaults },
        Options { color: Some([0.0, 0.0, f64::NAN]), ..defaults },
    ] {
        assert_eq!(prepare_lottie_input(GZIP, options, |_, _| unreachable!()), None);
    }
    let mut large = vec![0; MAXIMUM_JSON_SIZE + 1];
    large[..2].copy_from_slice(GZIP);
    assert_eq!(prepare_lottie_input(&large, defaults, |_, _| unreachable!()), None);
    large.pop();
    assert_eq!(prepare_lottie_input(&large, defaults, |_, _| Some(vec![])), Some(String::new()));
}

#[test]
fn enforce_decoded_limit_before_compaction() {
    let options = Options { color: Some([1.0; 3]), maximum_output_size: 3, ..Options::default() };
    let result = prepare_lottie_input(GZIP, options, |bytes, limit| {
        assert_eq!(bytes, GZIP);
        assert_eq!(limit, 3);
        Some(b"a b".to_vec())
    });
    assert_eq!(result.as_deref(), Some("ab"));
    for decoded in [None, Some(vec![255]), Some(vec![32; 4])] {
        assert_eq!(prepare_lottie_input(GZIP, options, |_, _| decoded), None);
    }
}

#[test]
fn long_malformed_candidates_and_combining_sequences() {
    let input = format!("{}{}{}", "\"k\":[".repeat(100_000), "9".repeat(500_000), " \u{301}".repeat(100_000));
    let options = Options { fitz_modifier: Some(0), ..Options::default() };
    assert_eq!(prepare_lottie_input(input.as_bytes(), options, |_, _| unreachable!()), Some(input));
}

#[test]
fn numbers_have_a_longest_length() {
    let options = Options { fitz_modifier: Some(0), ..Options::default() };
    for (zeros, is_changed) in [(16_382, true), (16_383, false)] {
        let input = format!("\"k\":[0.969,0.494,0.255,1.{}]", "0".repeat(zeros));
        let output = prepare_lottie_input(input.as_bytes(), options, |_, _| None).unwrap();
        assert_eq!(output != input, is_changed, "{zeros}");
    }
}
