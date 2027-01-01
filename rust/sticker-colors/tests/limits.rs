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

#[test]
fn color_keys_between_arrays_and_partial_keys() {
    let options = Options { color: Some([0.25, 0.5, 1.0]), ..Options::default() };
    for padding in ["", " ", "               "] {
        let arrays = format!("[{padding}[1,2],{padding}[3,4]]").repeat(128);
        let input = format!("k{arrays}  \u{301}\" k \" : [ 0,1,1,1]  \u{200d}kk\"k\":[0,1,1,1]\"k\":");
        let compact = "[[1,2],[3,4]]".repeat(128);
        let expected = format!("k{compact} \u{301}\" k \":[0,1,1,1]\u{200d}kk\"k\":[0.25,0.5,1.0,1]\"k\":");
        assert_eq!(prepare_lottie_input(input.as_bytes(), options, |_, _| None), Some(expected));
    }
}

#[test]
fn indented_arrays_keep_partial_blocks() {
    let options = Options { color: Some([0.25, 0.5, 1.0]), ..Options::default() };
    for n in 0..8 {
        let tail = "k".repeat(n);
        let input = format!("        [        [0],        [1]]  \"k\":[0,0,0,1] {tail}");
        let expected = format!("[[0],[1]]\"k\":[0.25,0.5,1.0,1]{tail}");
        assert_eq!(prepare_lottie_input(input.as_bytes(), options, |_, _| None), Some(expected));
    }
}

#[test]
fn tint_colors_written_with_exponents() {
    let input = br#"{"ty":"fl","c":{"a":0,"k":[1,0,0,1]}}"#;
    let tint = |data: &[u8], rgb| {
        let options = Options { color: Some(rgb), ..Options::default() };
        prepare_lottie_input(data, options, |_, _| unreachable!()).unwrap()
    };
    let first = tint(input, [1.0, 1e-5, 0.0]);
    let blue = [0.0, 0.0, 1.0];
    assert_eq!(tint(first.as_bytes(), blue), tint(input, blue));
    let tone = Options { fitz_modifier: Some(4), ..Options::default() };
    let prepare = |data: &[u8]| prepare_lottie_input(data, tone, |_, _| unreachable!()).unwrap();
    let decimal = prepare(br#"{"k":[1,0.6941,0.2235,1]}"#);
    assert_eq!(prepare(br#"{"k":[1E+0,6.941e-1,0.2235,1e0]}"#), decimal);
    for number in ["1e", "1e+", "1e-", "1e2e3"] {
        let text = format!(r#"{{"k":[{number},0,0,1]}}"#);
        assert_eq!(tint(text.as_bytes(), blue), text);
    }
}

#[test]
fn recolor_a_pretty_printed_lottie_without_changing_quoted_names() {
    let input = concat!(
        "{\n\t\"nm\": \"Magnification glass - right\",\r\n",
        "\t\"layers\": [{\"nm\": \"Shape Layer 1\", ",
        r#""shapes": [{"nm": "Stroke 1", "c": {"a": 0, "k": ["#,
        "\n\t0.411764705882, 0.537254901961, 0.611764705882, 1\n",
        "]}}]}], ",
        r#""label": "说 \"你好 世界\" \\ مرحبا بالعالم"}"#,
    );
    let options = Options { color: Some([0.25, 0.5, 1.0]), ..Options::default() };
    let result = prepare_lottie_input(input.as_bytes(), options, |_, _| unreachable!()).unwrap();
    assert_eq!(
        result,
        concat!(
            r#"{"nm":"Magnification glass - right","layers":[{"nm":"Shape Layer 1","shapes":[{"nm":"Stroke 1","c":{"a":0,"k":[0.25,0.5,1.0,1]}}]}],"#,
            r#""label":"说 \"你好 世界\" \\ مرحبا بالعالم"}"#,
        )
    );
}
