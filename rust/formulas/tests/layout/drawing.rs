use std::io::Write;
use std::ops::Range;

use telegram_formulas::*;

use crate::corpus::fingerprint;

fn exact<const COUNT: usize>(bytes: &mut Vec<u8>, values: [f64; COUNT]) {
    for value in values {
        bytes.push(b'#');
        bytes.extend(value.to_bits().to_be_bytes().iter().flat_map(|byte| [byte >> 4, byte & 15]).map(|digit| {
            let first = if digit < 10 { b'0' } else { b'a' - 10 };
            first + digit
        }));
    }
}

fn shape(bytes: &mut Vec<u8>, layout: &Layout, shape: &Shape, units_per_em: f64) {
    let within = |range: &Range<u32>| range.start as usize..range.end as usize;
    match shape {
        Shape::Sign { pieces, size, stretch, at } => {
            bytes.push(b'G');
            exact(bytes, [*size, *stretch, at.x, at.y]);
            for piece in &layout.pieces[within(pieces)] {
                write!(bytes, "{}", piece.glyph).unwrap();
                exact(bytes, [0.0, piece.up.into()]);
            }
        }
        Shape::Text { text, letters, size, at } => {
            let text = &layout.text[within(text)];
            write!(bytes, "T{}:{text}", text.len()).unwrap();
            exact(bytes, [*size, at.x, at.y]);
            let mut advance = 0;
            for letter in &layout.letters[within(letters)] {
                write!(bytes, "{}", letter.glyph).unwrap();
                exact(bytes, [f64::from(advance) * (size / units_per_em)]);
                advance += u32::from(letter.advance);
            }
        }
        Shape::Line { from, to, thickness, has_round_ends } => {
            bytes.push(if *has_round_ends { b'R' } else { b'L' });
            exact(bytes, [from.x, from.y, to.x, to.y, *thickness]);
        }
    }
}

fn drawing(bytes: &mut Vec<u8>, font: &Font, layout: &Layout) {
    let Some(drawing) = &layout.drawing else { return bytes.push(b'-') };
    exact(bytes, [drawing.width, drawing.ascent, drawing.descent, drawing.canvas[0], drawing.canvas[1]]);
    for value in &drawing.shapes {
        shape(bytes, layout, value, font.units_per_em());
    }
}

fn outside_size(text: &str, size: f64) -> TextSize {
    let seed = fingerprint(text.as_bytes());
    let part = |shift: u32, limit: u64| ((seed >> shift) % limit) as f64 / 1000.0 * size;
    let bounds = Bounds { x: part(11, 200), y: -part(21, 400), width: part(31, 1900), height: part(41, 1500) };
    TextSize { advance: part(0, 2000), bounds }
}

const SIZES: [f64; 8] = [7.3, 1.0, 5.9, 6.1, 17.0, 33.0, 64.0, 250.0];

pub fn layout(font: &Font, latex: &str) -> Vec<u8> {
    let laid_out = |size, mode, sizes: &[TextSize]| render(latex, font, size, mode, sizes).unwrap_or_default();
    let mut bytes = Vec::new();
    drawing(&mut bytes, font, &laid_out(20.0, Mode::Display, &[]));
    bytes.push(b' ');
    drawing(&mut bytes, font, &laid_out(12.0 * 1.12, Mode::Text, &[]));
    bytes.push(b' ');
    let size = SIZES[(fingerprint(latex.as_bytes()) % 8) as usize];
    let mut found = laid_out(size, Mode::Display, &[]);
    if !found.foreign.is_empty() {
        let outside = |foreign: &ForeignText| {
            outside_size(&found.text[foreign.text.start as usize..foreign.text.end as usize], foreign.size)
        };
        let sizes: Vec<_> = found.foreign.iter().map(outside).collect();
        found = laid_out(size, Mode::Display, &sizes);
    }
    drawing(&mut bytes, font, &found);
    bytes
}

pub fn font() -> Font {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/SwiftMath/Sources/SwiftMath/Resources");
    Font::read(&std::fs::read(format!("{folder}/latinmodern-math.otf")).unwrap()).unwrap()
}
