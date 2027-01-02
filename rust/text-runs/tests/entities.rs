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
fn video_timecodes_in_east_asian_brackets() {
    let title = "🎬 紹介（0:12）／続き「0:42」".encode_utf16().collect::<Vec<_>>();
    let chapter_list = "要約［0:08］・確認『0:15』・本編【0:25】".encode_utf16().collect::<Vec<_>>();
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        assert_eq!(
            timecodes(&title, &[], 60.0, punctuation),
            [Timecode { range: 6..10, seconds: 12 }, Timecode { range: 15..19, seconds: 42 }],
        );
        assert_eq!(
            timecodes(&chapter_list, &[], 60.0, punctuation),
            [
                Timecode { range: 3..7, seconds: 8 },
                Timecode { range: 12..16, seconds: 15 },
                Timecode { range: 21..25, seconds: 25 }
            ],
        );
        assert_eq!(timecodes(&title, &[], 30.0, punctuation), [Timecode { range: 6..10, seconds: 12 }]);
        let linked = 6..10;
        assert_eq!(
            timecodes(&title, std::slice::from_ref(&linked), 60.0, punctuation),
            [Timecode { range: 15..19, seconds: 42 }],
        );
    }
}

#[test]
fn emoji_separate_video_timecodes() {
    let caption = "🎬0:12🎵0:42".encode_utf16().collect::<Vec<_>>();
    let chapters = "0:01🎵🔥0:02🎬0:03".encode_utf16().collect::<Vec<_>>();
    let joined = "0:12a0:42".encode_utf16().collect::<Vec<_>>();
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        assert_eq!(
            timecodes(&caption, &[], 60.0, punctuation),
            [Timecode { range: 2..6, seconds: 12 }, Timecode { range: 8..12, seconds: 42 }],
        );
        assert_eq!(
            timecodes(&chapters, &[], 60.0, punctuation),
            [
                Timecode { range: 0..4, seconds: 1 },
                Timecode { range: 8..12, seconds: 2 },
                Timecode { range: 14..18, seconds: 3 }
            ],
        );
        assert_eq!(timecodes(&caption, &[], 12.0, punctuation), [Timecode { range: 2..6, seconds: 12 }]);
        let linked = 2..6;
        assert_eq!(
            timecodes(&caption, std::slice::from_ref(&linked), 60.0, punctuation),
            [Timecode { range: 8..12, seconds: 42 }],
        );
        assert!(timecodes(&joined, &[], 60.0, punctuation).is_empty());
    }
}

#[test]
fn video_chapters_without_spaces() {
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        for input in ["0:10-1:30", "0:10,1:30"] {
            let text: Vec<_> = input.encode_utf16().collect();
            let first = Timecode { range: 0..4, seconds: 10 };
            let second = Timecode { range: 5..9, seconds: 90 };
            assert_eq!(timecodes(&text, &[], 90.0, punctuation), [first, second]);
            assert_eq!(timecodes(&text, &[], 89.0, punctuation), [Timecode { range: 0..4, seconds: 10 }]);
            let linked = 0..4;
            assert_eq!(timecodes(&text, &[linked], 90.0, punctuation), [Timecode { range: 5..9, seconds: 90 }]);
        }
        for input in ["-1:00", "size-16:9", "v1-1:30"] {
            let text: Vec<_> = input.encode_utf16().collect();
            assert!(timecodes(&text, &[], 3600.0, punctuation).is_empty());
        }
        let text: Vec<_> = "0:10,16:9".encode_utf16().collect();
        assert_eq!(timecodes(&text, &[], 3600.0, punctuation), [Timecode { range: 0..4, seconds: 10 }]);
    }
}

#[test]
fn video_chapters_in_double_quotes() {
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        let text: Vec<_> = "🎬 \"1:30\"".encode_utf16().collect();
        assert_eq!(timecodes(&text, &[], 90.0, punctuation), [Timecode { range: 4..8, seconds: 90 }]);
        assert!(timecodes(&text, &[], 89.0, punctuation).is_empty());
        let text: Vec<_> = "\"16:9\" \"12:60\" \"1:60:00\"".encode_utf16().collect();
        assert!(timecodes(&text, &[], 86400.0, punctuation).is_empty());
        let text: Vec<_> = "12:34:56".encode_utf16().collect();
        assert_eq!(timecodes(&text, &[], 86400.0, punctuation), [Timecode { range: 0..8, seconds: 45296 }]);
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

#[test]
fn emoji_end_story_mentions_before_the_next_word() {
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        let scan = |text: &str| mentions(&text.encode_utf16().collect::<Vec<_>>(), punctuation);
        assert_eq!(scan("@alice🎉thanks").as_slice(), std::slice::from_ref(&(0..6)));
        assert_eq!(scan("🎬 @alice👩‍💻live, @bob_42🔥2"), [3..9, 20..27]);
        assert_eq!(scan("/start@my_bot🎉@alice_2, @bob"), [15..23, 25..29]);
        assert_eq!(scan("@alice🎵/start@my_bot @bob"), [0..6, 22..26]);
    }
}

#[test]
fn video_chapters_joined_by_dashes_and_east_asian_marks() {
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        for mark in ["\u{2010}", "\u{2013}", "\u{2014}", "、", "，", "،", "〜", "～", "~"] {
            let text: Vec<_> = format!("0:10{mark}1:30").encode_utf16().collect();
            let first = Timecode { range: 0..4, seconds: 10 };
            let second = Timecode { range: 5..9, seconds: 90 };
            assert_eq!(timecodes(&text, &[], 90.0, punctuation), [first, second], "{mark}");
            let text: Vec<_> = format!("0:10{mark}16:9 a{mark}1:30").encode_utf16().collect();
            assert_eq!(timecodes(&text, &[], 3600.0, punctuation), [Timecode { range: 0..4, seconds: 10 }], "{mark}");
        }
    }
}

#[test]
fn video_chapters_in_curly_quotes_and_east_asian_brackets() {
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        for marks in ["“”", "„“", "‘’", "«»", "»«", "‹›", "''", "〈〉", "《》", "〔〕", "〖〗", "｛｝", "｢｣"]
        {
            let [open, close] = marks.chars().collect::<Vec<_>>()[..] else { unreachable!() };
            let text: Vec<_> = format!("a {open}1:30{close}").encode_utf16().collect();
            assert_eq!(timecodes(&text, &[], 90.0, punctuation), [Timecode { range: 3..7, seconds: 90 }], "{marks}");
        }
        let text: Vec<_> = "“16:9” «2:1» '4:3' ’5:4".encode_utf16().collect();
        assert!(timecodes(&text, &[], 3600.0, punctuation).is_empty());
    }
}

#[test]
fn video_chapters_beside_symbol_emoji() {
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        for emoji in ["▶️", "▶", "⏱", "1️⃣", "⭐", "➡️", "↩️"] {
            let text: Vec<_> = format!("{emoji}0:12 {emoji}0:42").encode_utf16().collect();
            let width = emoji.encode_utf16().count();
            let first = Timecode { range: width..width + 4, seconds: 12 };
            let second = Timecode { range: 2 * width + 5..2 * width + 9, seconds: 42 };
            assert_eq!(timecodes(&text, &[], 60.0, punctuation), [first, second], "{emoji}");
        }
        let text: Vec<_> = "0:12❤️0:42".encode_utf16().collect();
        let first = Timecode { range: 0..4, seconds: 12 };
        let second = Timecode { range: 6..10, seconds: 42 };
        assert_eq!(timecodes(&text, &[], 60.0, punctuation), [first, second]);
        let text: Vec<_> = "⚽2:1 ⚽️3:0 ▶️16:9".encode_utf16().collect();
        assert!(timecodes(&text, &[], 3600.0, punctuation).is_empty());
    }
}

#[test]
fn keycap_digits_do_not_change_video_times() {
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        for key in ["1️⃣", "1\u{20e3}"] {
            let text: Vec<_> = format!("0:01{key}0:42").encode_utf16().collect();
            let next = 4 + key.encode_utf16().count();
            let first = Timecode { range: 0..4, seconds: 1 };
            let second = Timecode { range: next..next + 4, seconds: 42 };
            assert_eq!(timecodes(&text, &[], 60.0, punctuation), [first, second]);
            assert_eq!(timecodes(&text, &[], 1.0, punctuation), [Timecode { range: 0..4, seconds: 1 }]);
            let linked = next..text.len();
            assert_eq!(
                timecodes(&text, std::slice::from_ref(&linked), 60.0, punctuation),
                [Timecode { range: 0..4, seconds: 1 }]
            );
        }
        let text: Vec<_> = "0:11".encode_utf16().collect();
        assert_eq!(timecodes(&text, &[], 11.0, punctuation), [Timecode { range: 0..4, seconds: 11 }]);
    }
}

#[test]
fn symbol_emoji_end_story_mentions_before_the_next_word() {
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        let scan = |text: &str| mentions(&text.encode_utf16().collect::<Vec<_>>(), punctuation);
        assert_eq!(scan("@alice1️⃣@bob2\u{20e3}"), [0..6, 9..13]);
        assert_eq!(scan("@alice1 @bob2"), [0..7, 8..13]);
        assert_eq!(scan("@alice❤️thanks").as_slice(), std::slice::from_ref(&(0..6)));
        assert_eq!(scan("⭐@alice⭐live, @bob_42✨2"), [1..7, 14..21]);
        assert_eq!(scan("/start❤️@alice ❤️/start@my_bot"), [8..14]);
    }
}

#[test]
fn mentions_end_at_delimiters_and_stay_out_of_commands() {
    let cases: [(&str, &[std::ops::Range<usize>]); 13] = [
        ("/start@my_bot hello @alice_123 #tag_1", &[20..30]),
        ("/cmd @user #tag", &[5..10]),
        ("@user.name", &[0..5]),
        ("@a@b#c", &[0..2, 2..4]),
        ("#tag@user", &[4..9]),
        ("@user$end next", &[0..9]),
        ("@user/cmd", &[]),
        ("@user./cmd", &[0..5]),
        ("a/b@user", &[3..8]),
        ("😀/cmd@bot @user", &[11..16]),
        ("@", &[0..0]),
        ("no names", &[]),
        ("", &[]),
    ];
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        for (text, expected) in cases {
            let units: Vec<u16> = text.encode_utf16().collect();
            assert_eq!(mentions(&units, punctuation), expected, "{text}");
        }
    }
}

#[test]
fn timecodes_fit_the_media_and_stay_out_of_other_entities() {
    let text = "0:00 intro, (01:30) middle [1:00:00] end 2:00:00 too_far";
    let units: Vec<u16> = text.encode_utf16().collect();
    let edge = "x0:10 (0:10) [0:20] 0:30abc 0:40a50 😀0:50";
    let edge_units: Vec<u16> = edge.encode_utf16().collect();
    let mixed = "😀 0:10 1:20 2:30";
    let mixed_units: Vec<u16> = mixed.encode_utf16().collect();
    let existing = [13..17, 3..7, 9..9];
    for punctuation in [Punctuation::Unicode15, Punctuation::Unicode16] {
        assert_eq!(
            timecodes(&units, &[], 3600.0, punctuation),
            [
                Timecode { range: 0..4, seconds: 0 },
                Timecode { range: 13..18, seconds: 90 },
                Timecode { range: 28..35, seconds: 3600 },
            ]
        );
        assert!(timecodes(&"no digits here".encode_utf16().collect::<Vec<_>>(), &[], 600.0, punctuation).is_empty());
        assert!(
            timecodes(&"12345 without colon".encode_utf16().collect::<Vec<_>>(), &[], 600.0, punctuation).is_empty()
        );
        assert_eq!(
            timecodes(&edge_units, &[], 600.0, punctuation),
            [
                Timecode { range: 7..11, seconds: 10 },
                Timecode { range: 14..18, seconds: 20 },
                Timecode { range: 20..24, seconds: 30 },
                Timecode { range: 38..42, seconds: 50 },
            ]
        );
        assert!(timecodes(&"0:10".encode_utf16().collect::<Vec<_>>(), &[0..4], 600.0, punctuation).is_empty());
        assert_eq!(
            timecodes(&mixed_units, &existing, 200.0, punctuation),
            [Timecode { range: 8..12, seconds: 80 }]
        );
    }
    let long: Vec<u16> = format!("{}:59", "0".repeat(10_000)).encode_utf16().collect();
    assert_eq!(parse_timecode(&long), Some(59));
}
