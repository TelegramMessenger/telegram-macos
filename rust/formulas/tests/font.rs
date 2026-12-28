use telegram_formulas::*;

const FONT: &str = "/../../packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf";
const FORMULA: &str = "\\sqrt[3]{\\left(\\frac{\\hat{x}^2}{\\begin{matrix}1\\\\2\\\\3\\\\4\\\\5\\\\6\\end{matrix}}\\right\\}}\\sum_1^n\\vec{ab}";

fn file() -> Vec<u8> {
    std::fs::read(format!("{}{FONT}", env!("CARGO_MANIFEST_DIR"))).unwrap()
}

fn number(bytes: &[u8], at: usize, length: usize) -> usize {
    bytes[at..at + length].iter().fold(0, |number, byte| number << 8 | usize::from(*byte))
}

fn table(bytes: &[u8], name: &[u8]) -> (usize, usize) {
    let record = bytes.windows(4).position(|tag| tag == name).unwrap();
    (number(bytes, record + 8, 4), number(bytes, record + 12, 4))
}

fn refused(change: impl Fn(&mut Vec<u8>)) -> Option<&'static str> {
    let mut bytes = file();
    change(&mut bytes);
    Font::read(&bytes).err().map(|error| error.table)
}

fn below(state: &mut u64, limit: usize) -> usize {
    *state = state.wrapping_mul(0x5851_F42D_4C95_7F2D).wrapping_add(0x1405_7B7E_F767_814F);
    ((*state >> 33) % limit as u64) as usize
}

fn is_read(bytes: &[u8]) -> bool {
    let Ok(font) = Font::read(bytes) else { return false };
    render(FORMULA, &font, 20.0, Mode::Display, &[]).unwrap();
    true
}

#[test]
fn a_missing_table_is_named() {
    let rename = |name: &'static [u8]| {
        refused(|bytes| {
            let at = bytes.windows(4).position(|tag| tag == name).unwrap();
            bytes[at] = b'x';
        })
    };
    for name in ["head", "maxp", "hhea", "hmtx", "cmap", "CFF ", "MATH"] {
        assert_eq!(rename(name.as_bytes()), Some(name));
    }
    assert_eq!(rename(b"name"), None);
}

#[test]
fn numbers_of_glyphs_are_checked() {
    let groups = |bytes: &[u8]| {
        let start = table(bytes, b"cmap").0;
        let count = number(bytes, start + 2, 2);
        let tables = (0..count).map(|record| start + number(bytes, start + 8 + record * 8, 4));
        tables.into_iter().find(|at| number(bytes, *at, 2) == 12).unwrap() + 16
    };
    let last_glyph = |bytes: &[u8]| number(bytes, table(bytes, b"maxp").0 + 4, 2) - 1;
    let set =
        |bytes: &mut Vec<u8>, at: usize, value: usize| bytes[at..at + 2].copy_from_slice(&(value as u16).to_be_bytes());
    for (more, answer) in [(0, None), (1, Some("cmap"))] {
        let change = |bytes: &mut Vec<u8>| {
            let (at, glyph) = (groups(bytes), last_glyph(bytes) + more);
            let length = number(bytes, at + 4, 4) - number(bytes, at, 4);
            set(bytes, at + 10, glyph - length);
        };
        assert_eq!(refused(change), answer);
    }
    let repeated = |bytes: &mut Vec<u8>| {
        let at = groups(bytes);
        bytes.copy_within(at..at + 4, at + 12);
    };
    assert_eq!(refused(repeated), Some("cmap"));
    let beyond_unicode = |bytes: &mut Vec<u8>| {
        let at = groups(bytes);
        set(bytes, at + 4, 0x11);
    };
    assert_eq!(refused(beyond_unicode), Some("cmap"));
    let covered = |bytes: &[u8], values: usize| {
        let glyphs = table(bytes, b"MATH").0;
        let glyphs = glyphs + number(bytes, glyphs + 6, 2);
        let values = glyphs + number(bytes, glyphs + values, 2);
        values + number(bytes, values, 2)
    };
    for values in [0, 2] {
        let count = |bytes: &[u8]| number(bytes, covered(bytes, values) + 2, 2);
        let size = |bytes: &[u8]| if number(bytes, covered(bytes, values), 2) == 1 { 2 } else { 6 };
        let last = |bytes: &[u8]| covered(bytes, values) + 4 + (count(bytes) - 1) * size(bytes);
        let changed = |at: &dyn Fn(&[u8]) -> usize, value: &dyn Fn(&[u8]) -> usize| {
            refused(|bytes| {
                let (at, value) = (at(bytes), value(bytes));
                set(bytes, at, value);
            })
        };
        assert_eq!(changed(&last, &|bytes| last_glyph(bytes) + 1), Some("MATH"));
        assert_eq!(changed(&last, &|_| 0), Some("MATH"));
        assert_eq!(changed(&|bytes| covered(bytes, values) + 2, &|bytes| count(bytes) - 1), Some("MATH"));
    }
}

#[test]
fn constants_cut_short_are_refused() {
    let whole = table(&file(), b"MATH").1;
    let cut = |length: usize| {
        refused(|bytes| {
            let record = bytes.windows(4).position(|tag| tag == b"MATH").unwrap();
            let start = table(bytes, b"MATH").0;
            let moved = (bytes.len() as u32).to_be_bytes();
            bytes[record + 8..record + 12].copy_from_slice(&moved);
            bytes.extend_from_within(start..start + length);
        })
    };
    assert_eq!([10, 14, 222].map(cut), [Some("MATH"); 3]);
    assert_eq!(cut(whole), None);
}

#[test]
fn a_file_that_is_too_large_is_refused() {
    let mut bytes = file();
    bytes.resize(MAXIMUM_FONT_BYTES, 0);
    assert!(is_read(&bytes));
    bytes.push(0);
    assert!(!is_read(&bytes));
}

#[test]
fn a_font_cut_short_is_refused() {
    let bytes = file();
    let length = bytes.len() - 128;
    for end in (0..2_000).step_by(37).chain((2_000..length).step_by(9_973)) {
        assert!(!is_read(&bytes[..end]), "{end}");
    }
}

#[test]
fn a_damaged_font_never_panics() {
    let bytes = file();
    let state = &mut 1;
    let mut refused = 0;
    for name in ["MATH", "cmap", "CFF ", "head", "hhea", "hmtx", "maxp"] {
        let (start, length) = table(&bytes, name.as_bytes());
        for _ in 0..if cfg!(debug_assertions) { 6 } else { 60 } {
            let mut damaged = bytes.clone();
            for _ in 0..1 + below(state, 20) {
                let place = below(state, 4);
                let at = start + below(state, if place == 0 { length } else { length.min(400) });
                damaged[at] = [0, 0xFF, 0x7F, below(state, 256) as u8][below(state, 4)];
            }
            refused += usize::from(!is_read(&damaged));
        }
    }
    assert!(refused > 10);
}
