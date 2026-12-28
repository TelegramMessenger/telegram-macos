use telegram_picture_filters::story_image_histograms;

const WIDTH: usize = 64;
const PIXELS: usize = WIDTH * WIDTH;

#[test]
fn story_histograms_match_swift() {
    let channels: Vec<[u8; 4]> =
        (0..PIXELS).map(|pixel| [pixel as u8, (pixel * 7) as u8, (pixel * 123) as u8, 255]).collect();

    let mut state = 1337u32;
    let mut next_byte = || {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (state >> 24) as u8
    };
    let random: Vec<[u8; 4]> = (0..PIXELS)
        .map(|_| {
            let alpha = next_byte();
            [next_byte().min(alpha), next_byte().min(alpha), next_byte().min(alpha), alpha]
        })
        .collect();

    let mut boundary_pixels = Vec::new();
    for bin in 1..48 {
        let boundary = (bin * 25_600u32).div_ceil(48);
        for target in boundary - 1..=boundary + 1 {
            let rgb = (0..=255)
                .flat_map(|green| (0..=255).map(move |red| (red, green)))
                .find_map(|(red, green)| {
                    let blue_weight = target.checked_sub(red * 21 + green * 72)?;
                    (blue_weight <= 7 * 255 && blue_weight % 7 == 0)
                        .then(|| [red as u8, green as u8, (blue_weight / 7) as u8, 255])
                })
                .unwrap();
            boundary_pixels.push(rgb);
        }
    }
    let luma: Vec<[u8; 4]> = boundary_pixels.into_iter().cycle().take(PIXELS).collect();

    let cases = [
        ("red", vec![[255, 0, 0, 255]; PIXELS]),
        ("clear", vec![[0, 0, 0, 0]; PIXELS]),
        ("flat", vec![[42, 91, 115, 137]; PIXELS]),
        ("white", vec![[255, 255, 255, 255]; PIXELS]),
        ("channels", channels),
        ("lcg", random),
        ("luma", luma),
    ];

    let mut swift_lines = include_str!("story_histograms_swift.txt").lines();
    for (name, pixels) in cases {
        let mut expected = swift_lines.next().unwrap().split_whitespace();
        assert_eq!(expected.next(), Some(name));
        let counts = story_image_histograms(pixels.as_flattened()).unwrap();
        for count in counts.as_flattened() {
            assert_eq!(Some(*count), expected.next().map(|count| count.parse().unwrap()), "{name}");
        }
        assert!(expected.next().is_none(), "{name}");
    }
    assert!(swift_lines.next().is_none());
}

#[test]
fn story_histograms_reject_invalid_byte_counts() {
    let pixels = [0; 4 * PIXELS + 4];
    for count in [0, 4, 4 * PIXELS - 4, 4 * PIXELS - 1, 4 * PIXELS + 1, 4 * PIXELS + 4] {
        assert_eq!(story_image_histograms(&pixels[..count]), None);
    }
}
