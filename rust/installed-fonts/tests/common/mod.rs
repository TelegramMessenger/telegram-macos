use telegram_installed_fonts::{Catalog, Face, Style};

const NAMES: &[&str] = &[
    "Sans",
    "Book",
    "A",
    "B",
    "Mono",
    "Fixed",
    "Café",
    "Cafe\u{301}",
    "한",
    "한",
    "שמש",
    "👩‍🚀",
    "a\r\nb",
    "Emoji",
    "Noto Color Emoji",
    "Vendor EMOJI",
    "AppleColorEmoji",
    "Ω",
    "",
    "🧑🏽‍💻",
    "字体",
];
const STYLES: &[&str] = &[
    "Regular",
    "Book",
    "Roman",
    "Normal",
    "Bold",
    "Italic",
    "Oblique",
    "Bold Italic",
    "Bold Oblique",
    "Heavy",
    "SemiBold",
    "ExtraBold Italic",
    "Bold Condensed",
    "Thin",
    "Bold\u{301}",
    "Regular\u{200d}",
    "",
];
const TEXT: &[&str] = &["Sans", "Book", "A"];
const MONO: &[&str] = &["Mono", "Fixed"];
const EMOJI: &[&str] = &["Noto Color Emoji", "Emoji"];

struct Roll(u64);
impl Roll {
    fn next(&mut self, n: usize) -> usize {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 32) as usize % n
    }
    fn name(&mut self) -> &'static str {
        NAMES[self.next(NAMES.len())]
    }
    fn style(&mut self) -> &'static str {
        STYLES[self.next(STYLES.len())]
    }
}

struct Row {
    family: [&'static str; 2],
    styles: [&'static str; 2],
    post: [&'static str; 1],
    flags: usize,
}

pub fn answer(seed: u64, size: Option<usize>) -> [i64; 6] {
    let mut r = Roll(seed);
    let count = size.unwrap_or_else(|| r.next(12));
    let rows: Vec<_> = (0..count)
        .map(|_| Row {
            family: [r.name(), r.name()],
            styles: [r.style(), r.style()],
            post: [r.name()],
            flags: r.next(256),
        })
        .collect();
    let faces: Vec<_> = rows
        .iter()
        .map(|row| Face {
            families: &row.family[..1 + (row.flags & 1)],
            styles: &row.styles[..(row.flags >> 1) % 3],
            post_script: &row.post[..(row.flags >> 3) & 1],
            true_type: row.flags & 16 != 0,
            has_outlines: row.flags & 32 != 0,
        })
        .collect();
    let fonts = Catalog::new(&faces);
    let name = r.name();
    let flags = r.next(16);
    let request = (flags & 1 != 0).then_some(name);
    let families = if flags & 2 != 0 { MONO } else { TEXT };
    let style = Style { bold: flags & 4 != 0, italic: flags & 8 != 0 };
    let selection = fonts.typeface(request, TEXT, EMOJI, |id| rows[id].flags & 64 != 0);
    [
        fonts.named(name),
        selection.as_ref().map(|c| c.primary),
        selection.as_ref().and_then(|c| c.text).map(|(_, index)| index),
        selection.as_ref().and_then(|c| c.emoji),
        fonts.file(request, families, style),
        fonts.covering('漢', families, style, |id, _| rows[id].flags & 128 != 0),
    ]
    .map(|x| x.map_or(-1, |i| i as i64))
}
