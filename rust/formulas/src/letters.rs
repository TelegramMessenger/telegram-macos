use crate::formula::FontStyle;

const GREEK_SYMBOLS: [char; 6] = ['\u{3F5}', '\u{3D1}', '\u{3F0}', '\u{3D5}', '\u{3F1}', '\u{3D6}'];

#[derive(Clone, Copy)]
enum Letter {
    Capital(u32),
    Small(u32),
    Digit(u32),
    CapitalGreek(u32),
    SmallGreek(u32),
    GreekSymbol(u32),
    Other,
}

fn letter(character: char) -> Letter {
    let code = u32::from(character);
    match character {
        'A'..='Z' => Letter::Capital(code - 0x41),
        'a'..='z' => Letter::Small(code - 0x61),
        '0'..='9' => Letter::Digit(code - 0x30),
        '\u{391}'..='\u{3A9}' => Letter::CapitalGreek(code - 0x391),
        '\u{3B1}'..='\u{3C9}' => Letter::SmallGreek(code - 0x3B1),
        _ => match GREEK_SYMBOLS.iter().position(|symbol| *symbol == character) {
            Some(index) => Letter::GreekSymbol(index as u32),
            None => Letter::Other,
        },
    }
}

fn italic(character: char) -> Option<u32> {
    match (character, letter(character)) {
        ('h', _) => Some(0x210E),
        ('\u{131}', _) => Some(0x1D6A4),
        ('\u{237}', _) => Some(0x1D6A5),
        (_, Letter::Capital(index)) => Some(0x1D434 + index),
        (_, Letter::Small(index)) => Some(0x1D44E + index),
        (_, Letter::CapitalGreek(index)) => Some(0x1D6E2 + index),
        (_, Letter::SmallGreek(index)) => Some(0x1D6FC + index),
        (_, Letter::GreekSymbol(index)) => Some(0x1D716 + index),
        _ => None,
    }
}

fn usual(character: char) -> Option<u32> {
    match letter(character) {
        Letter::CapitalGreek(_) => None,
        _ => italic(character),
    }
}

fn bold(character: char, is_italic: bool) -> Option<u32> {
    let shift = |upright: u32, slanted: u32| if is_italic { slanted } else { upright };
    match letter(character) {
        Letter::Capital(index) => Some(shift(0x1D400, 0x1D468) + index),
        Letter::Small(index) => Some(shift(0x1D41A, 0x1D482) + index),
        Letter::Digit(index) => Some(0x1D7CE + index),
        Letter::CapitalGreek(index) => Some(shift(0x1D6A8, 0x1D71C) + index),
        Letter::SmallGreek(index) => Some(shift(0x1D6C2, 0x1D736) + index),
        Letter::GreekSymbol(index) => Some(shift(0x1D6DC, 0x1D750) + index),
        Letter::Other => None,
    }
}

fn plain(character: char, capitals: u32, small: u32, digits: u32) -> Option<u32> {
    match letter(character) {
        Letter::Capital(index) => Some(capitals + index),
        Letter::Small(index) => Some(small + index),
        Letter::Digit(index) if digits > 0 => Some(digits + index),
        _ => usual(character),
    }
}

pub(crate) fn styled(character: char, style: FontStyle) -> char {
    let code = match (style, character) {
        (FontStyle::Default, _) => usual(character),
        (FontStyle::Roman, _) => None,
        (FontStyle::Italic, _) => italic(character),
        (FontStyle::Bold, _) => bold(character, false),
        (FontStyle::BoldItalic, _) => bold(character, true),
        (FontStyle::Typewriter, _) => plain(character, 0x1D670, 0x1D68A, 0x1D7F6),
        (FontStyle::SansSerif, _) => plain(character, 0x1D5A0, 0x1D5BA, 0x1D7E2),
        (FontStyle::Calligraphic, 'B') => Some(0x212C),
        (FontStyle::Calligraphic, 'E') => Some(0x2130),
        (FontStyle::Calligraphic, 'F') => Some(0x2131),
        (FontStyle::Calligraphic, 'H') => Some(0x210B),
        (FontStyle::Calligraphic, 'I') => Some(0x2110),
        (FontStyle::Calligraphic, 'L') => Some(0x2112),
        (FontStyle::Calligraphic, 'M') => Some(0x2133),
        (FontStyle::Calligraphic, 'R') => Some(0x211B),
        (FontStyle::Calligraphic, 'e') => Some(0x212F),
        (FontStyle::Calligraphic, 'g') => Some(0x210A),
        (FontStyle::Calligraphic, 'o') => Some(0x2134),
        (FontStyle::Calligraphic, 'A'..='Z') => Some(0x1D49C + u32::from(character) - 0x41),
        (FontStyle::Calligraphic, _) => usual(character),
        (FontStyle::Fraktur, 'C') => Some(0x212D),
        (FontStyle::Fraktur, 'H') => Some(0x210C),
        (FontStyle::Fraktur, 'I') => Some(0x2111),
        (FontStyle::Fraktur, 'R') => Some(0x211C),
        (FontStyle::Fraktur, 'Z') => Some(0x2128),
        (FontStyle::Fraktur, _) => plain(character, 0x1D504, 0x1D51E, 0),
        (FontStyle::Blackboard, 'C') => Some(0x2102),
        (FontStyle::Blackboard, 'H') => Some(0x210D),
        (FontStyle::Blackboard, 'N') => Some(0x2115),
        (FontStyle::Blackboard, 'P') => Some(0x2119),
        (FontStyle::Blackboard, 'Q') => Some(0x211A),
        (FontStyle::Blackboard, 'R') => Some(0x211D),
        (FontStyle::Blackboard, 'Z') => Some(0x2124),
        (FontStyle::Blackboard, _) => plain(character, 0x1D538, 0x1D552, 0x1D7D8),
    };
    code.and_then(char::from_u32).unwrap_or(character)
}
