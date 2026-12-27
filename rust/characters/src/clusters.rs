use crate::canonical::is_plain;
use crate::properties::RANGES;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Property {
    Any,
    Control,
    Prepend,
    Extend,
    Spacing,
    Joiner,
    Picture,
    Consonant,
    Region,
    Leading,
    Vowel,
    Trailing,
    Syllable,
    ClosedSyllable,
}

#[inline]
fn find(character: char) -> (Property, u8) {
    let value = u32::from(character);
    match RANGES.get(RANGES.partition_point(|range| range.1 < value)) {
        Some(&(first, _, property, class)) if first <= value => (property, class),
        _ => (Property::Any, 0),
    }
}

#[inline]
fn property(character: char) -> Property {
    match u32::from(character) {
        0x20..=0x7E | 0x400..=0x482 | 0x61D..=0x64A | 0x3041..=0x3096 | 0x30A1..=0x30FC | 0x3400..=0xA4CF => {
            Property::Any
        }
        0x200D => Property::Joiner,
        0x1100..=0x115F | 0xA960..=0xA97C => Property::Leading,
        0x1160..=0x11A7 | 0xD7B0..=0xD7C6 => Property::Vowel,
        0x11A8..=0x11FF | 0xD7CB..=0xD7FB => Property::Trailing,
        value @ 0xAC00..=0xD7A3 if (value - 0xAC00).is_multiple_of(28) => Property::Syllable,
        0xAC00..=0xD7A3 => Property::ClosedSyllable,
        0x1F1E6..=0x1F1FF => Property::Region,
        _ => find(character).0,
    }
}

fn links_consonants(character: char) -> bool {
    matches!(character, '\u{94D}' | '\u{9CD}' | '\u{ACD}' | '\u{B4D}' | '\u{C4D}' | '\u{D4D}')
}

#[derive(Clone, Copy, Default)]
struct Context {
    picture: bool,
    consonant: bool,
    linked: bool,
    region: bool,
}

impl Context {
    fn breaks(&mut self, left: Property, right: Property, character: char) -> bool {
        use Property::*;
        let before = *self;
        (self.picture, self.consonant) = (false, false);
        match (left, right) {
            (Control, _) | (_, Control) | (Any, Any) => true,
            (Leading, Leading | Vowel | Syllable | ClosedSyllable) => false,
            (Syllable | Vowel, Vowel | Trailing) | (ClosedSyllable | Trailing, Trailing) => false,
            (_, Extend | Joiner) => {
                self.picture = left == Picture || (before.picture && left == Extend);
                self.consonant = (left == Consonant || before.consonant) && character != '\u{200C}';
                self.linked = before.linked || (self.consonant && links_consonants(character));
                false
            }
            (_, Spacing) | (Prepend, _) => false,
            (Joiner, Picture) => !before.picture,
            (Region, Region) => {
                self.region = !before.region;
                before.region
            }
            (_, Consonant) if before.consonant && before.linked => {
                self.linked = false;
                false
            }
            _ => true,
        }
    }
}

#[inline]
pub fn cluster_end(text: &str, start: usize) -> usize {
    if let [first, second, ..] = text.as_bytes()[start..]
        && first.is_ascii()
        && second.is_ascii()
    {
        return start + 1 + usize::from([first, second] == *b"\r\n");
    }
    let mut characters = text[start..].char_indices();
    let Some((_, first)) = characters.next() else { return start };
    let mut left = property(first);
    let mut context = Context::default();
    for (offset, character) in characters {
        let right = property(character);
        if context.breaks(left, right, character) {
            return start + offset;
        }
        left = right;
    }
    text.len()
}

#[inline]
pub fn joins_the_next(character: char) -> bool {
    property(character) == Property::Prepend
}

#[inline]
pub fn joins_the_last(character: char) -> bool {
    matches!(property(character), Property::Extend | Property::Joiner | Property::Spacing)
}

pub fn extends_the_last(character: char) -> bool {
    property(character) == Property::Extend
}

#[inline]
pub fn combining_class(character: char) -> u8 {
    if is_plain(character) || matches!(character, '\u{AC00}'..='\u{D7A3}') { 0 } else { find(character).1 }
}
