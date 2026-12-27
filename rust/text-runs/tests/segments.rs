#![forbid(unsafe_code)]

use std::fmt::Write;
use std::io::{BufRead, BufReader};
use telegram_text_runs::segments::{Format::*, Layer, Style, pieces};

fn answer(seed: u32) -> String {
    let mut state = seed;
    let mut pick = |n: usize| {
        state = state.wrapping_mul(1664525).wrapping_add(1013904223);
        (state >> 8) as usize % n
    };
    let text: Vec<_> = "a🙂b".repeat(pick(5)).encode_utf16().collect();
    let mut peer = vec![];
    let mut preview = vec![];
    for start in (0..text.len()).step_by(4) {
        let face_and_ink = pick(4) as u32;
        let key = pick(9) as u32;
        peer.push(Layer {
            range: start..start + 4,
            format: Base {
                face_and_ink,
                link: (key != 8).then_some(key),
                strike: pick(2) == 0,
                underline: pick(2) == 0,
            },
        });
    }
    for _ in 0..pick(14) {
        let start = pick(text.len() + 3);
        let range = start..start + pick(8);
        let kind = pick(13);
        let k = pick(8) as u32;
        let format = match kind {
            1 => Strike,
            2 | 3 => Underline,
            4 => Spoiler,
            5 => Monospace,
            6 => Sticker(Some(k)),
            7 => Quote(k),
            8 => Language(k),
            9 | 10 => Link(k),
            11 => Sticker(None),
            _ => Boundary,
        };
        peer.push(Layer { range: range.clone(), format });
        let format = match kind % 5 {
            0 if !range.is_empty() && range.end <= text.len() => {
                Base { face_and_ink: k, link: None, strike: k % 2 == 1, underline: k >= 4 }
            }
            1 => Strike,
            2 => Spoiler,
            3 | 4 if range.end <= text.len() => Emoji(if kind % 5 == 3 { k } else { 8 }),
            _ => continue,
        };
        preview.push(Layer { range, format });
    }
    let mut out = seed.to_string();
    for (i, layers) in [peer, preview].iter().enumerate() {
        out.push('|');
        let mut rows: Vec<(Style, String)> = vec![];
        for piece in pieces(text.len(), layers) {
            let part = String::from_utf16_lossy(&text[piece.range]);
            if piece.continues {
                rows.last_mut().unwrap().1.push_str(&part);
            } else {
                rows.push((piece.style, part));
            }
        }
        let key = |v: Option<u32>| v.map_or(-1, i64::from);
        for (s, value) in rows {
            let flags =
                u8::from(s.strike) + 2 * u8::from(s.underline) + 4 * u8::from(s.spoiler) + 8 * u8::from(s.monospace);
            write!(out, "{},{flags},", s.face_and_ink).unwrap();
            if i == 0 {
                write!(out, "{},{},{},{}", key(s.link), key(s.sticker), key(s.quote), key(s.language)).unwrap();
            } else {
                write!(out, "{}", key(s.emoji)).unwrap();
            }
            out.push(':');
            for (j, u) in value.encode_utf16().enumerate() {
                if j > 0 {
                    out.push(',');
                }
                write!(out, "{u}").unwrap();
            }
            out.push(';');
        }
    }
    out
}

#[test]
fn same_segments_as_swift() {
    let check = |line: &str| assert_eq!(answer(line.split_once('|').unwrap().0.parse().unwrap()), line);
    for line in include_str!("segments.txt").lines() {
        check(line);
    }
    if let Some(path) = std::env::var_os("SEGMENT_CASES") {
        for line in BufReader::new(std::fs::File::open(path).unwrap()).lines() {
            check(&line.unwrap());
        }
    }
}

#[test]
fn a_non_sticker_hides_the_sticker_until_its_end() {
    let layers = [
        Layer { range: 0..5, format: Sticker(Some(7)) },
        Layer { range: 2..4, format: Sticker(None) },
        Layer { range: 1..3, format: Emoji(8) },
    ];
    let got = pieces(5, &layers);
    assert_eq!(got.iter().map(|p| p.style.sticker).collect::<Vec<_>>(), [Some(7), Some(7), None, None, Some(7)]);
    assert!(got.iter().all(|p| !p.continues));
}

#[test]
fn ordered_ranges_keep_the_base_in_gaps_and_cuts_inside_matching_styles() {
    let layers = [
        Layer { range: 0..8, format: Base { face_and_ink: 3, strike: true, underline: false, link: Some(5) } },
        Layer { range: 1..2, format: Link(5) },
        Layer { range: 2..4, format: Link(9) },
        Layer { range: 4..5, format: Base { face_and_ink: 7, strike: false, underline: true, link: None } },
        Layer { range: 6..7, format: Boundary },
    ];
    let got = pieces(8, &layers);
    let base = Style { face_and_ink: 3, strike: true, link: Some(5), ..Style::default() };
    let other = Style { face_and_ink: 7, underline: true, ..Style::default() };
    let parts: Vec<_> = got.iter().map(|p| (p.range.clone(), p.style, p.continues)).collect();
    assert_eq!(
        parts,
        [
            (0..1, base, false),
            (1..2, base, true),
            (2..4, Style { link: Some(9), ..base }, false),
            (4..5, other, false),
            (5..6, base, false),
            (6..7, base, true),
            (7..8, base, true),
        ]
    );
}

#[test]
fn adjacent_emoji_keep_separate_pieces_even_with_the_same_key() {
    let layers = [Layer { range: 0..2, format: Emoji(0) }, Layer { range: 2..4, format: Emoji(0) }];
    let got = pieces(4, &layers);
    assert_eq!(got.len(), 2);
    assert!(got.iter().all(|p| p.style.emoji == Some(0) && !p.continues));
}

#[test]
fn empty_marks_still_cut_the_text_before_decoding() {
    let layers = [Layer { range: 0..4, format: Strike }, Layer { range: 2..2, format: Link(1) }];
    let got = pieces(4, &layers);
    assert_eq!(got.iter().map(|p| (p.range.clone(), p.continues)).collect::<Vec<_>>(), [(0..2, false), (2..4, true)]);
    assert!(got.iter().all(|p| p.style.strike && p.style.link.is_none()));
}
