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

static FREQUENT: [Property; 0x3400] = {
    let mut properties = [Property::Any; 0x3400];
    let mut index = 0;
    while index < RANGES.len() {
        let (mut value, last, property, _) = RANGES[index];
        while value <= last && value < 0x3400 {
            properties[value as usize] = property;
            value += 1;
        }
        index += 1;
    }
    properties[0x200D] = Property::Joiner;
    properties
};

#[inline]
fn property(character: char) -> Property {
    match u32::from(character) {
        value @ (..0x1100 | 0x1200..0x3400) => FREQUENT[value as usize],
        0x3400..=0xA4CF => Property::Any,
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
    matches!(
        character as u32,
        0x94D | 0x9CD | 0xACD | 0xB4D | 0xC4D | 0xD4D | 0x1039 | 0x17D2 | 0x1A60 | 0x1B44 | 0x1BAB | 0xA9C0
            | 0xAAF6 | 0x10A3F | 0x11133 | 0x113D0 | 0x1193E | 0x11A47 | 0x11A99 | 0x11F42
    )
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

static STANDS_ALONE: [u64; 0x800] = {
    let mut bits = [u64::MAX; 0x800];
    let mut index = 0;
    while index < RANGES.len() {
        let (first, last, property, _) = RANGES[index];
        if matches!(property, Property::Extend | Property::Spacing | Property::Joiner | Property::Prepend) {
            bits = without(bits, first, last);
        }
        index += 1;
    }
    bits = without(bits, 0xD, 0xD);
    bits = without(bits, 0x200D, 0x200D);
    bits = without(bits, 0x1100, 0x11FF);
    bits = without(bits, 0xA960, 0xA97C);
    bits = without(bits, 0xD7B0, 0xD7FF);
    without(bits, 0x1F1E6, 0x1F1FF)
};

const fn without(mut bits: [u64; 0x800], mut value: u32, last: u32) -> [u64; 0x800] {
    while value <= last && value < 0x2_0000 {
        bits[value as usize / 64] &= !(1 << (value % 64));
        value += 1;
    }
    bits
}

#[inline]
fn lone_length(text: &[u8]) -> usize {
    let holds = |place: usize, last: u8| STANDS_ALONE.get(place).is_some_and(|bits| bits >> (last & 63) & 1 != 0);
    let part = |byte: u8| usize::from(byte & 63);
    match *text {
        [lead, ..] if lead.is_ascii() => usize::from(lead != b'\r'),
        [lead @ 0xC2..=0xDF, last, ..] if holds(part(lead & 31), last) => 2,
        [lead @ 0xE0..=0xEF, middle, last, ..] if holds(part(lead & 15) << 6 | part(middle), last) => 3,
        [lead @ 0xF0..=0xFF, second, third, last, ..]
            if holds(part(lead & 7) << 12 | part(second) << 6 | part(third), last) =>
        {
            4
        }
        _ => 0,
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
    other_cluster_end(text, start)
}

fn other_cluster_end(text: &str, start: usize) -> usize {
    let rest = &text.as_bytes()[start..];
    let length = lone_length(rest);
    if length != 0 && (length == rest.len() || lone_length(&rest[length..]) != 0) {
        return start + length;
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

static COMBINING_SMALL: [u8; 0x70] = {
    let mut classes = [0; 0x70];
    let mut index = 0;
    while index < RANGES.len() {
        let (mut value, last, _, class) = RANGES[index];
        if value < 0x370 && last >= 0x300 && class != 0 {
            if value < 0x300 {
                value = 0x300;
            }
            while value <= last && value < 0x370 {
                classes[(value - 0x300) as usize] = class;
                value += 1;
            }
        }
        index += 1;
    }
    classes
};

#[inline]
pub fn combining_class(character: char) -> u8 {
    let value = u32::from(character);
    if value < 0x300 {
        0
    } else if value < 0x370 {
        COMBINING_SMALL[(value - 0x300) as usize]
    } else if is_plain(character) || matches!(character, '\u{AC00}'..='\u{D7A3}') {
        0
    } else {
        find(character).1
    }
}
