use telegram_qr_writer::{Code, Correction};

const LEVELS: [Correction; 4] = [Correction::Low, Correction::Medium, Correction::Quartile, Correction::High];

fn digest<'a>(codes: impl IntoIterator<Item = &'a Code>) -> u64 {
    codes.into_iter().fold(0xcbf2_9ce4_8422_2325, |digest, code| {
        (0..code.size() * code.size()).fold(digest, |digest, index| {
            let dark = code.is_dark(index % code.size(), index / code.size());
            (digest ^ u64::from(dark)).wrapping_mul(0x100_0000_01b3)
        })
    })
}

fn size(text: &str, correction: Correction) -> Option<usize> {
    Code::new(text, correction).map(|code| code.size())
}

#[test]
fn known_code() {
    let code = Code::new("https://t.me/telegram", Correction::Quartile).unwrap();
    let rows: Vec<String> = (0..code.size())
        .map(|y| (0..code.size()).map(|x| if code.is_dark(x, y) { '#' } else { '.' }).collect())
        .collect();
    assert_eq!(
        rows,
        [
            "#######..#######.#.##.#######",
            "#.....#..#...#.#...#..#.....#",
            "#.###.#.##.#..#..##...#.###.#",
            "#.###.#....######.#...#.###.#",
            "#.###.#.##.##....##...#.###.#",
            "#.....#.#..#.#####.##.#.....#",
            "#######.#.#.#.#.#.#.#.#######",
            "..........#.#......##........",
            ".#..#.#.###.##..#...##.##.#..",
            ".###......#..#.#..##...#..###",
            "..#..##....##.#..###.#.####.#",
            "##.###..##.##.##.#####..##.##",
            "####..##.#.##....##.#..#....#",
            "#.#.....#.#....#..#.#.#.#.#.#",
            ".##..####.##....##...##.#...#",
            "..##.#.....#.#..###.#.##.#..#",
            ".#.##.##.#.#.##...##....#..#.",
            "#....#..#.###.#.##.###..###.#",
            "...#####..#.#...#.#.#.....#.#",
            "...##.....#####..##.....##..#",
            "###...#..##...##.#.#######.#.",
            "........#..#.#####..#...#.#.#",
            "#######....#.#.#..###.#.#...#",
            "#.....#...#.####...##...##.##",
            "#.###.#.#######.#..######..##",
            "#.###.#..#.#.##...#....#.###.",
            "#.###.#........#.#####...#.##",
            "#.....#.##..#..###.....#.#.##",
            "#######..#.#.....#....#.##.#.",
        ]
    );
}

#[test]
fn capacity() {
    for (correction, bytes, digits) in LEVELS
        .into_iter()
        .zip([(2953, 7089), (2331, 5596), (1663, 3993), (1273, 3057)])
        .map(|(correction, (bytes, digits))| (correction, bytes, digits))
    {
        assert_eq!(size(&"a".repeat(bytes), correction), Some(177));
        assert_eq!(size(&"a".repeat(bytes + 1), correction), None);
        assert_eq!(size(&"1".repeat(digits), correction), Some(177));
        assert_eq!(size(&"1".repeat(digits + 1), correction), None);
    }
}

#[test]
fn unsupported_text() {
    assert_eq!(size("", Correction::Quartile), None);
    assert_eq!(size("Привет", Correction::Quartile), None);
    assert_eq!(size("é", Correction::Quartile), Some(21));
}

#[test]
fn letters_with_a_separate_accent() {
    for (accent, bases, letters) in [
        ('\u{300}', "AEIOUaeiou", "ÀÈÌÒÙàèìòù"),
        ('\u{301}', "AEIOUYaeiouy", "ÁÉÍÓÚÝáéíóúý"),
        ('\u{302}', "AEIOUaeiou", "ÂÊÎÔÛâêîôû"),
        ('\u{303}', "ANOano", "ÃÑÕãñõ"),
        ('\u{308}', "AEIOUaeiouy", "ÄËÏÖÜäëïöüÿ"),
        ('\u{30A}', "Aa", "Åå"),
        ('\u{327}', "Cc", "Çç"),
    ] {
        for (base, letter) in bases.chars().zip(letters.chars()) {
            let separate = Code::new(&format!("1{base}{accent}2"), Correction::Low);
            assert!(separate.is_some(), "{letter}");
            assert_eq!(separate, Code::new(&format!("1{letter}2"), Correction::Low), "{letter}");
        }
    }
    for text in ["\u{301}", "x\u{301}", "a\u{301}\u{301}", "Å\u{301}", "\u{212B}", "a\u{340}"] {
        assert_eq!(size(text, Correction::Low), None, "{text}");
    }
}

#[test]
fn outside_is_light() {
    let code = Code::new("a", Correction::Low).unwrap();
    assert!(code.is_dark(0, 0));
    assert!(!code.is_dark(usize::MAX, 0));
    assert!(!code.is_dark(0, code.size()));
}

fn samples() -> Vec<String> {
    let link = "https://t.me/proxy?server=1.2.3.4&port=443&secret=ee00112233445566778899";
    let doubled: String = link.chars().chain("/AbC123456789xyz".chars()).flat_map(|letter| [letter, letter]).collect();
    let mut samples = [
        "a",
        "https://t.me/telegram",
        link,
        "ton://transfer/UQAREREREREREREREREREREREREREREREREREREREREREbvW",
        "tg://login?token=AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA",
    ]
    .map(String::from)
    .to_vec();
    for length in (5..600).step_by(45) {
        samples.push("0123456789".repeat(length / 10 + 1));
        samples.push("HTTPS://T.ME/".repeat(length / 13 + 1));
        samples.push(doubled.chars().take(length).collect());
    }
    samples
}

#[test]
fn codes_that_core_image_measured_and_read() {
    let checked: [([usize; 47], u64); 4] = [
        (
            [
                21, 25, 33, 29, 33, 21, 21, 21, 25, 29, 29, 29, 33, 37, 33, 37, 41, 37, 41, 45, 37, 49, 45, 41, 53, 45,
                45, 53, 45, 45, 57, 45, 49, 61, 45, 49, 61, 45, 53, 65, 45, 53, 69, 45, 57, 69, 45,
            ],
            0xbb54_06ad_64fc_c4f3,
        ),
        (
            [
                21, 25, 33, 33, 33, 21, 21, 21, 25, 29, 33, 29, 37, 41, 37, 41, 45, 37, 49, 49, 41, 53, 49, 45, 57, 49,
                49, 61, 49, 53, 65, 49, 53, 65, 49, 57, 69, 49, 57, 73, 49, 61, 77, 49, 61, 77, 49,
            ],
            0xd504_8f52_16d3_f5d2,
        ),
        (
            [
                21, 29, 41, 37, 37, 21, 21, 21, 29, 33, 37, 33, 41, 49, 41, 49, 53, 45, 57, 57, 49, 61, 57, 53, 65, 57,
                57, 69, 57, 61, 77, 57, 61, 77, 57, 65, 81, 57, 69, 85, 57, 69, 89, 57, 73, 93, 57,
            ],
            0xd7e7_63be_c54e_128a,
        ),
        (
            [
                21, 29, 45, 41, 45, 21, 25, 21, 33, 37, 41, 37, 49, 53, 45, 53, 61, 49, 61, 65, 57, 69, 65, 57, 77, 65,
                61, 81, 65, 65, 85, 65, 69, 89, 65, 73, 93, 65, 77, 97, 65, 81, 97, 65, 81, 105, 65,
            ],
            0x321a_a0cf_b087_fa86,
        ),
    ];
    for (correction, (sizes, expected)) in LEVELS.into_iter().zip(checked) {
        let codes: Vec<Code> = samples().iter().map(|text| Code::new(text, correction).unwrap()).collect();
        assert_eq!(codes.iter().map(Code::size).collect::<Vec<_>>(), sizes, "{correction:?}");
        assert_eq!(digest(&codes), expected, "{correction:?}");
    }
}

#[test]
fn large_codes_of_mixed_text_stay_the_same() {
    let parts = ["0123456789012345678", "HTTPS://T.ME/ADDSTICKERS/", "https://t.me/addlist/Zq_x-7?a=b&c=d"];
    let text: String = (0..60).map(|index| format!("{}{index}", parts[index % 3])).collect();
    let checked = [
        (
            700,
            [81, 93, 109, 121],
            [0xcbb7_7977_1595_b88e, 0x2ea8_4cd9_a188_b0cb, 0xd70a_17d7_0ffb_c3e7, 0xdf47_20cb_d3fc_e46d],
        ),
        (
            1000,
            [97, 109, 129, 145],
            [0x3323_edaa_b041_6b01, 0x4cde_eb56_0119_e1d5, 0xb458_4e38_bfcb_5898, 0x1306_7456_1953_2008],
        ),
        (
            1270,
            [109, 121, 145, 161],
            [0x48ad_dfe5_864d_ecad, 0x1c0d_6c6b_9d93_90c9, 0x722a_a8db_0d2d_4c3a, 0xfa34_8a64_9d56_57fa],
        ),
    ];
    for (length, sizes, digests) in checked {
        for (index, correction) in LEVELS.into_iter().enumerate() {
            let code = Code::new(&text[..length], correction).unwrap();
            assert_eq!(code.size(), sizes[index], "{length} {correction:?}");
            assert_eq!(digest([&code]), digests[index], "{length} {correction:?}");
        }
    }
}
