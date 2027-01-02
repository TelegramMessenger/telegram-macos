mod common;
use telegram_animation_upload::*;

#[test]
fn recorded_swift_answers() {
    let answers = include_str!("swift.txt");
    assert_eq!(answers.lines().count(), 400);
    for line in answers.lines() {
        let (seed, expected) = line.split_once(' ').unwrap();
        let seed: u32 = seed.parse().unwrap();
        assert_eq!(common::answer(seed), expected, "borrowed seed {seed}");
        assert_eq!(common::owned_answer(seed, false), expected, "owned seed {seed}");
    }
}

#[test]
fn file_name_precedes_the_trimmed_caption() {
    assert_eq!(name_hint(Some("x.bin"), " y.tgs.gz "), Some("x"));
    assert_eq!(name_hint(Some("x.tgs\u{301}"), " y.tgs.gz\r\n"), Some("y"));
    assert_eq!(name_hint(Some("x\u{600}.bin"), "👩‍💻.tgs"), Some("👩‍💻"));
    assert_eq!(name_hint(None, ".bin"), Some(""));
    assert_eq!(upload_key("a", "tgs"), "a");
    assert_eq!(upload_key("a", ""), "a");
    assert_eq!(upload_key("a", "png"), "a.png");
}

#[test]
fn unsupported_plans_are_refused_before_sending() {
    let files = [File { name: "é", bytes: b"" }];
    assert_eq!(Plan::new(&files, Timing::default()).err(), Some(Refusal::NonAsciiFileName));
    assert_eq!(Plan::new(&[], Timing { attempts: -1, ..Default::default() }).err(), Some(Refusal::NegativeAttempts));
}
