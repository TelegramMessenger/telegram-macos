#![forbid(unsafe_code)]

use telegram_sticker_colors::{Options, prepare_lottie_input};

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

#[test]
fn swift_outputs() {
    for (i, row) in include_str!("swift.txt").lines().enumerate() {
        let [modifier, rgb, limit, input, expected]: [&str; 5] = row.split('|').collect::<Vec<_>>().try_into().unwrap();
        let options = Options {
            fitz_modifier: modifier.parse().ok(),
            color: (!rgb.is_empty()).then(|| {
                rgb.split(',').map(|s| s.parse().unwrap()).collect::<Vec<_>>().try_into().unwrap()
            }),
            maximum_output_size: limit.parse().unwrap(),
        };
        let actual = prepare_lottie_input(&bytes(input), options, |_, _| None);
        let expected = (expected != "-").then(|| String::from_utf8(bytes(expected)).unwrap());
        assert_eq!(actual, expected, "Swift case {}", i + 1);
    }
}
