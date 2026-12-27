mod scene;

use scene::answer;

#[test]
fn pictures_match_the_recorded_answers_of_swift() {
    let mut lines = include_str!("swift.txt").lines();
    let mut count = 0;
    while let (Some(scene), Some(expected)) = (lines.next(), lines.next()) {
        let (known, image) = answer(scene).unwrap();
        let image = image.unwrap();
        let expected: Vec<&str> = expected.split(' ').collect();
        let (pixels, words) = expected.split_last().unwrap();
        let known: Vec<&str> = known.split(' ').collect();
        assert_eq!(known[..known.len() - 1], words[..words.len() - 1], "{scene}");
        assert_eq!(image.pixels.len() * 2, pixels.len());
        for (i, byte) in image.pixels.iter().enumerate() {
            let expected = u8::from_str_radix(&pixels[i * 2..i * 2 + 2], 16).unwrap();
            assert!(byte.abs_diff(expected) <= 1, "{scene}: byte {i} is {byte} and not {expected}");
        }
        count += 1;
    }
    assert_eq!(count, 90);
}
