#![forbid(unsafe_code)]

#[path = "whole_fonts/documents.rs"]
mod documents;

use telegram_pdf::{
    File, Lexer,
    font::{Family, Font, FontSource, Fonts, Letter, Style},
};

struct OpenSans;

impl FontSource for OpenSans {
    fn replacements(&self, style: Style) -> Vec<&[u8]> {
        assert_eq!(style, Style { family: Family::Sans, bold: false, italic: false });
        vec![documents::OPEN_SANS]
    }
}

#[derive(Debug, PartialEq)]
struct Outlines {
    contours: usize,
    points: usize,
    checksum: u64,
}

impl Outlines {
    fn add(&mut self, value: u64) {
        self.checksum = (self.checksum ^ value).wrapping_mul(1_099_511_628_211);
    }
}

fn read(
    (pdf, bytes): &(Vec<u8>, Vec<u8>),
    source: &dyn FontSource,
    vertical: bool,
    mut check: impl FnMut(usize, usize, &Letter),
) -> Outlines {
    let mut file = File::open(pdf).unwrap();
    assert_eq!(file.pages.len(), 1);
    let page = file.pages[0].clone();
    let contents = file.stream(page.dictionary.get("Contents")).unwrap();
    let data = file.data(&contents).unwrap();
    let tokens: Vec<_> = Lexer::new(&data, false).collect();
    let font = tokens.iter().position(|token| token.word() == Some("Tf")).unwrap();
    let show = tokens.iter().position(|token| token.word() == Some("Tj")).unwrap();
    let codes = tokens[show - 1].string().unwrap();
    assert_eq!(codes, bytes);
    let resources = file.dictionary(page.resources.get("Font")).unwrap();
    let info = file.dictionary(resources.get(tokens[font - 2].name().unwrap())).unwrap();
    let mut face = Font::read(&info, &mut file, &mut Fonts::new(source)).unwrap();
    assert_eq!(face.is_vertical, vertical);
    let mut outlines = Outlines { contours: 0, points: 0, checksum: 0xcbf29ce484222325 };
    let mut at = 0;
    let mut i = 0;
    while at < codes.len() {
        let start = at;
        let letter = face.letter(codes, &mut at, &mut file.budget).unwrap();
        assert!(at > start);
        assert_eq!(letter.is_space, &codes[start..at] == b" ");
        check(i, at, &letter);
        let paths = face.outline(letter.code, &mut file.budget);
        assert_eq!(paths.is_empty(), letter.is_space, "glyph {i}");
        outlines.contours += paths.len();
        outlines.points += paths.points().len();
        outlines.add(paths.len() as u64);
        for path in paths.iter() {
            outlines.add(path.len() as u64);
            for &point in path {
                for coordinate in point {
                    assert!(coordinate.is_finite());
                    outlines.add((coordinate * 1_000_000.).round() as i64 as u64);
                }
            }
        }
        i += 1;
    }
    assert_eq!(at, codes.len());
    assert!(face.letter(codes, &mut at, &mut file.budget).is_none());
    assert!(!file.budget.stopped());
    outlines
}

fn simple(doc: (Vec<u8>, Vec<u8>), source: &dyn FontSource, text: &str, widths: &[u16], unit: f64) -> Outlines {
    assert_eq!(doc.1.len(), widths.len());
    assert_eq!(doc.1.len(), text.chars().count());
    let mut actual = String::new();
    let result = read(&doc, source, false, |i, at, letter| {
        assert_eq!(at, i + 1);
        assert_eq!(letter.code, i64::from(doc.1[i]));
        assert_eq!(letter.origin, [0., 0.]);
        assert_eq!(letter.advance, f64::from(widths[i]) * unit, "glyph {i}");
        let decoded = letter.text.as_deref().unwrap();
        assert_eq!(decoded.chars().count(), 1);
        actual.push_str(decoded);
    });
    assert_eq!(actual, text);
    result
}

#[test]
fn win_ansi_and_mac_roman_reach_the_same_replacement_outlines() {
    let widths = [
        1290, 1138, 689, 1150, 532, 1253, 1150, 517, 1138, 532, 1023, 1256, 532, 2048, 532, 1295, 1256, 1112, 976, 730,
        837, 1232, 1896,
    ];
    for mac in [false, true] {
        let result = simple(documents::western(mac), &OpenSans, "Café déjà vu \u{2014} Ångström", &widths, 1. / 2048.);
        assert_eq!(result, Outlines { contours: 36, points: 1599, checksum: 0xce7236a91cf2b584 });
    }
}

#[test]
fn embedded_open_type_cff_follows_the_formula() {
    let widths = [
        389, 500, 500, 278, 500, 500, 332, 778, 332, 500, 278, 500, 500, 389, 332, 778, 332, 500, 278, 500, 500, 332,
        778, 332, 500, 500, 278, 500, 500,
    ];
    let result = simple(documents::formula(), &(), "(12.50 + 7.25) + 8.25 = 28.00", &widths, 0.001);
    assert_eq!(result, Outlines { contours: 31, points: 1090, checksum: 0xba0564ee2511a818 });
}

#[test]
fn differences_keep_ligatures_and_combining_text_distinct_from_glyphs() {
    let doc = documents::ligatures();
    let names = [" ", "c", "a", "f", "e\u{301}", "fi", "n", "i"];
    let widths = [260, 476, 556, 336, 562, 589, 613, 252];
    let mut text = String::new();
    let result = read(&doc, &(), false, |i, at, letter| {
        let slot = usize::from(doc.1[i] - 32);
        assert_eq!(at, i + 1);
        assert_eq!(letter.code, i64::from(doc.1[i]));
        assert_eq!(letter.text.as_deref(), Some(names[slot]));
        assert_eq!(letter.advance, f64::from(widths[slot]) * 0.001);
        assert_eq!(letter.origin, [0., 0.]);
        text.push_str(letter.text.as_deref().unwrap());
    });
    assert_eq!(text, "cafe\u{301} fiance\u{301} fiance\u{301} ".repeat(16));
    assert_eq!(result, Outlines { contours: 432, points: 19008, checksum: 0xbbd07d837030cfe5 });
}

#[test]
fn mixed_code_lengths_select_cids_and_glyphs_in_both_directions() {
    let ends = [1, 2, 3, 4, 6, 8, 10, 11, 14, 18, 19];
    let codes: [i64; 11] = [0x41, 0x42, 0x43, 0x20, 0x8140, 0x8141, 0x8142, 0x20, 0x900101, 0xa0010203, 0x20];
    let cids = [2, 3, 4, 1, 5, 6, 7, 1, 8, 9, 1];
    let texts = ["A", "B", "C", " ", "e\u{301}", "fi", "Å", " ", "Ж", "𝛀", " "];
    let widths = [0.632, 0.646, 0.630, 0.260, 0.562, 0.589, 0.632, 0.260, 0.841, 0.781, 0.260];
    for vertical in [false, true] {
        let result = read(&documents::mixed(vertical), &(), vertical, |i, at, letter| {
            let j = i % ends.len();
            assert_eq!(at, 19 * (i / ends.len()) + ends[j]);
            assert_eq!(letter.code, codes[j] << 24 | cids[j]);
            assert_eq!(letter.text.as_deref(), Some(texts[j]));
            let metrics = match (vertical, cids[j]) {
                (false, _) => (widths[j], [0., 0.]),
                (true, 2..=4) => (-0.92, [0.315, 0.8]),
                (true, 5) => (-0.99, [0.281, 0.85]),
                (true, 6) => (-0.98, [0.294, 0.86]),
                _ => (-1., [widths[j] / 2., 0.88]),
            };
            assert_eq!((letter.advance, letter.origin), metrics, "glyph {i}");
        });
        assert_eq!(result, Outlines { contours: 144, points: 5472, checksum: 0xa9aba731884c7d25 });
    }
}
