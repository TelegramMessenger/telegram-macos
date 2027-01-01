use std::ops::Range;

use telegram_characters::{is_number, joins_the_last};

use super::{
    element::Look,
    is_name_byte, is_space,
    list::Marker,
    style::{BOLD, INVISIBLE, ITALIC, PREFORMATTED, PRE_LINE, STRIKETHROUGH, UNDERLINE},
};
use crate::letters::{contains, is_alone, letter_at};

const HEAVY: f64 = 600.0;
const UNKNOWN: u8 = 0x7f;
const ADDRESS_END: u8 = 0;

#[derive(Clone, Copy)]
enum Property {
    Display,
    Visibility,
    Font,
    Weight,
    Slant,
    Decoration,
    Space,
    SpaceCollapse,
    ListMarker,
    ListStyle,
}

struct Declaration {
    property: Property,
    values: Range<usize>,
    is_important: bool,
}

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Display {
    InlineFlow,
    Hidden,
    Contents,
    Inline,
    InlineTable,
    Line,
    Items { is_line: bool },
}

#[derive(Default)]
pub(super) struct Css {
    text: Vec<u8>,
    closers: Vec<u8>,
    declarations: Vec<Declaration>,
}

impl Css {
    pub fn apply(&mut self, css: &[u8], look: &mut Look, marker: &mut Option<Marker>) -> (Option<Display>, bool) {
        self.read(css);
        let mut shown = None;
        let mut makes_marker = true;
        for is_important in [false, true] {
            for declaration in &self.declarations {
                if declaration.is_important != is_important {
                    continue;
                }
                let values = &self.text[declaration.values.clone()];
                match declaration.property {
                    Property::Display if is_display(values) => {
                        shown = Some(display(values));
                        makes_marker = words(values).any(|word| {
                            matches!(word, b"list-item" | b"revert" | b"revert-layer")
                                || contains(word, b"var(--")
                                || contains(word, b"env(")
                        });
                    }
                    Property::Display => {}
                    Property::ListMarker => {
                        if let Some(value) = only(values).and_then(Marker::from_css) {
                            *marker = Some(value);
                        }
                    }
                    Property::ListStyle => {
                        let kind = words(values).filter(|word| *word != b"none").find_map(Marker::from_css);
                        if let Some(value) =
                            kind.or_else(|| words(values).any(|word| word == b"none").then_some(Marker::None))
                        {
                            *marker = Some(value);
                        }
                    }
                    property => restyle(look, property, values),
                }
            }
        }
        (shown, makes_marker)
    }

    fn read(&mut self, css: &[u8]) {
        self.text.clear();
        self.closers.clear();
        self.declarations.clear();
        let mut start = 0;
        let mut colon = None;
        let mut bang = None;
        let mut cursor = 0;
        while let Some(&byte) = css.get(cursor) {
            cursor += 1;
            let next = css.get(cursor).copied();
            let closer = self.closers.last().copied();
            if byte == b'\\' {
                let (letter, end) = escaped(css, cursor);
                self.text.push(letter);
                cursor = end;
                continue;
            }
            if matches!(closer, Some(b'"' | b'\'' | ADDRESS_END)) {
                let is_address = closer == Some(ADDRESS_END);
                let end = if is_address { Some(b')') } else { closer };
                if Some(byte) == end || byte == b'\n' && !is_address {
                    self.closers.pop();
                }
            } else if byte == b'/' && next == Some(b'*') {
                cursor = comment_end(css, cursor);
                self.text.push(b' ');
                continue;
            } else if Some(byte) == closer {
                self.closers.pop();
            } else {
                match byte {
                    b'"' | b'\'' => self.closers.push(byte),
                    b'(' => self.closers.push(match self.text[start..].ends_with(b"url") {
                        true if !starts_with_quote(&css[cursor..]) => ADDRESS_END,
                        _ => b')',
                    }),
                    b'[' | b'{' => self.closers.push(byte + 2),
                    0xc2 if next == Some(0xa0) => {
                        cursor += 1;
                        self.text.push(b' ');
                        continue;
                    }
                    b';' if closer.is_none() => {
                        self.finish(start, colon.take(), bang.take());
                        start = self.text.len();
                        continue;
                    }
                    b':' if closer.is_none() && colon.is_none() => colon = Some(self.text.len()),
                    b'!' if closer.is_none() && bang.is_none() => bang = Some(self.text.len()),
                    _ => {}
                }
            }
            self.text.push(byte.to_ascii_lowercase());
        }
        self.finish(start, colon, bang);
    }

    fn finish(&mut self, start: usize, colon: Option<usize>, bang: Option<usize>) {
        let Some(colon) = colon else { return };
        let Some(property) = property(&self.text[start..colon]) else {
            return;
        };
        if bang.is_some_and(|bang| !is_only(&self.text[bang + 1..], b"important")) {
            return;
        }
        self.declarations.push(Declaration {
            property,
            values: colon + 1..bang.unwrap_or(self.text.len()),
            is_important: bang.is_some(),
        });
    }
}

fn escaped(css: &[u8], start: usize) -> (u8, usize) {
    const MOST_DIGITS: usize = 6;
    let digits = css[start..].iter().take(MOST_DIGITS);
    let digits = digits.map_while(|&byte| char::from(byte).to_digit(16));
    let (code, count) = digits.fold((0, 0), |(code, count), digit| (code << 4 | digit, count + 1));
    let (code, mut end) = match count {
        0 => (css.get(start).map(|&byte| byte.into()), start + 1),
        _ => (Some(code), start + count),
    };
    if count > 0 && css.get(end).is_some_and(|&byte| is_space(byte)) {
        end += 1;
    }
    let letter = code.and_then(|code| u8::try_from(code).ok());
    let letter = letter.filter(|&letter| is_name_byte(letter));
    (letter.map_or(UNKNOWN, |letter| letter.to_ascii_lowercase()), end)
}

fn comment_end(css: &[u8], star: usize) -> usize {
    let end = css[star + 1..].windows(2).position(|pair| pair == b"*/").map(|place| star + place + 3);
    end.unwrap_or(css.len())
}

fn starts_with_quote(css: &[u8]) -> bool {
    let first = css.iter().find(|&&byte| !is_space(byte));
    matches!(first, Some(b'"' | b'\''))
}

fn property(name: &[u8]) -> Option<Property> {
    Some(match only(name)? {
        b"display" => Property::Display,
        b"visibility" => Property::Visibility,
        b"font" => Property::Font,
        b"font-weight" => Property::Weight,
        b"font-style" => Property::Slant,
        b"text-decoration" | b"text-decoration-line" => Property::Decoration,
        b"list-style-type" => Property::ListMarker,
        b"list-style" => Property::ListStyle,
        b"white-space" => Property::Space,
        b"white-space-collapse" => Property::SpaceCollapse,
        _ => return None,
    })
}

fn words(values: &[u8]) -> impl Iterator<Item = &[u8]> {
    values.split(|&byte| is_space(byte)).filter(|word| !word.is_empty())
}

fn only(values: &[u8]) -> Option<&[u8]> {
    let mut words = words(values);
    let first = words.next()?;
    words.next().is_none().then_some(first)
}

fn is_only(values: &[u8], word: &[u8]) -> bool {
    only(values) == Some(word)
}

fn number(word: &[u8]) -> Option<f64> {
    if word.ends_with(b".") {
        return None;
    }
    str::from_utf8(word).ok()?.parse().ok()
}

fn weight(word: &[u8]) -> Option<f64> {
    match word {
        b"normal" | b"lighter" => Some(400.0),
        b"bold" | b"bolder" => Some(700.0),
        _ => str::from_utf8(word)
            .ok()?
            .parse::<i64>()
            .map(|value| value as f64)
            .ok()
            .or_else(|| number(word).filter(|value| (1.0..=1000.0).contains(value))),
    }
}

fn slant(word: &[u8]) -> Option<bool> {
    match word {
        b"normal" => Some(false),
        b"italic" | b"oblique" => Some(true),
        _ => None,
    }
}

fn space(values: &[u8], shorthand: bool) -> Option<&[u8]> {
    let mut words = words(values);
    let first = words.next()?;
    let Some(second) = words.next() else { return Some(first) };
    if words.next().is_some() {
        return None;
    }
    let mode = match (first, second) {
        (b"preserve", b"nowrap") => return Some(first),
        (mode, b"wrap" | b"nowrap") | (b"wrap" | b"nowrap", mode) if shorthand => mode,
        _ => return None,
    };
    matches!(mode, b"preserve" | b"preserve-breaks" | b"break-spaces" | b"collapse").then_some(mode)
}

fn restyle(look: &mut Look, property: Property, values: &[u8]) {
    match property {
        Property::Display | Property::ListMarker | Property::ListStyle => {}
        Property::Visibility => match only(values) {
            Some(b"hidden" | b"collapse") => look.set(INVISIBLE, Some(true)),
            Some(b"visible" | b"initial") => look.set(INVISIBLE, Some(false)),
            Some(b"inherit" | b"unset") => look.set(INVISIBLE, None),
            _ => {}
        },
        Property::Font => {
            if let Some((is_bold, is_italic)) = font(values) {
                look.set(BOLD, is_bold);
                look.set(ITALIC, is_italic);
            }
        }
        Property::Weight | Property::Slant => {
            let mut words = words(values);
            let Some(first) = words.next() else { return };
            let flag = if matches!(property, Property::Weight) { BOLD } else { ITALIC };
            match first {
                b"initial" if words.next().is_none() => look.set(flag, Some(false)),
                b"inherit" | b"unset" if words.next().is_none() => look.set(flag, None),
                _ => {
                    let value = if flag == BOLD { weight(first).map(|w| w >= HEAVY) } else { slant(first) };
                    if value.is_some() {
                        look.set(flag, value);
                    }
                }
            }
        }
        Property::Space | Property::SpaceCollapse => {
            let Some(mode) = space(values, matches!(property, Property::Space)) else { return };
            let keep = match mode {
                b"inherit" | b"unset" => None,
                b"pre" | b"pre-wrap" | b"preserve" | b"break-spaces" => Some(true),
                b"pre-line" | b"preserve-breaks" | b"normal" | b"nowrap" | b"initial" | b"collapse" => Some(false),
                _ => return,
            };
            look.set(PREFORMATTED, keep);
            look.set(PRE_LINE, keep.map(|_| matches!(mode, b"pre-line" | b"preserve-breaks")));
        }
        Property::Decoration => {
            for (flag, name) in [(UNDERLINE, &b"underline"[..]), (STRIKETHROUGH, b"line-through")] {
                look.set(flag, words(values).any(|word| word == name).then_some(true));
            }
        }
    }
}

fn display(values: &[u8]) -> Display {
    let has = |names: &[&[u8]]| words(values).any(|word| names.contains(&word));
    let is_line = !words(values).any(|word| word.starts_with(b"inline") || word.starts_with(b"-webkit-inline"));
    if is_only(values, b"none") {
        Display::Hidden
    } else if is_only(values, b"contents") {
        Display::Contents
    } else if matches!(only(values), Some(b"inline" | b"inline-block"))
        || has(&[b"inline"]) && has(&[b"flow", b"flow-root"])
    {
        Display::InlineFlow
    } else if is_only(values, b"inline-table") {
        Display::InlineTable
    } else if has(&[b"flex", b"grid", b"inline-flex", b"inline-grid", b"-webkit-flex", b"-webkit-inline-flex"]) {
        Display::Items { is_line }
    } else if is_line && has(&[b"block", b"flow-root", b"list-item", b"table", b"-webkit-box"]) {
        Display::Line
    } else {
        Display::Inline
    }
}

#[rustfmt::skip]
fn is_display(values: &[u8]) -> bool {
    if words(values).any(|word| contains(word, b"var(--") || contains(word, b"env(")) {
        return true;
    }
    let is_outer = |word: &[u8]| word == b"block" || word == b"inline";
    let mut parts = words(values);
    let (Some(first), second, None) = (parts.next(), parts.next(), parts.next()) else {
        return false;
    };
    if let Some(second) = second {
        let inner = if is_outer(first) { second } else { first };
        return is_outer(first) != is_outer(second)
            && matches!(inner, b"flow" | b"flow-root" | b"flex" | b"grid" | b"grid-lanes" | b"table");
    }
    matches!(
        first,
        b"none" | b"block" | b"inline" | b"inline-block" | b"flow" | b"flow-root" | b"contents" | b"list-item"
        | b"flex" | b"inline-flex" | b"grid" | b"inline-grid" | b"grid-lanes" | b"inline-grid-lanes" | b"table"
        | b"inline-table" | b"table-row" | b"table-cell" | b"table-caption" | b"table-row-group"
        | b"table-header-group" | b"table-footer-group" | b"-webkit-box" | b"-webkit-inline-box" | b"-webkit-flex"
        | b"-webkit-inline-flex" | b"initial" | b"inherit" | b"unset" | b"revert" | b"revert-layer"
    )
}

fn is_oblique_angle(word: &[u8]) -> bool {
    let units: [(&[u8], f64); 4] =
        [(b"deg", 90.0), (b"grad", 100.0), (b"rad", std::f64::consts::FRAC_PI_2), (b"turn", 0.25)];
    units.iter().any(|&(unit, limit)| word.strip_suffix(unit).and_then(number).is_some_and(|n| n.abs() <= limit))
}

fn font(values: &[u8]) -> Option<(Option<bool>, Option<bool>)> {
    if let Some(word) = only(values) {
        return match word {
            b"inherit" | b"unset" => Some((None, None)),
            b"initial" | b"caption" | b"icon" | b"menu" | b"message-box" | b"small-caption" | b"status-bar" => {
                Some((Some(false), Some(false)))
            }
            _ => None,
        };
    }
    let mut parts = words(values).peekable();
    let mut heaviness = None;
    let mut italic = false;
    let mut count = 0;
    while let Some(&word) = parts.peek() {
        if slant(word) == Some(true) {
            if italic {
                return None;
            }
            italic = true;
        } else if word != b"normal" && !is_width(word) {
            let Some(value) = weight(word).filter(|value| (1.0..=1000.0).contains(value)) else { break };
            if heaviness.replace(value).is_some() {
                return None;
            }
        }
        count += 1;
        if count > 4 {
            return None;
        }
        parts.next();
        if word == b"oblique" {
            parts.next_if(|angle| is_oblique_angle(angle));
        }
    }
    let rest: Vec<&[u8]> = parts.collect();
    has_size_and_family(String::from_utf8_lossy(&rest.join(&b' ')).as_bytes())
        .then_some((Some(heaviness.is_some_and(|weight| weight >= HEAVY)), Some(italic)))
}

#[rustfmt::skip]
fn is_width(word: &[u8]) -> bool {
    matches!(
        word,
        b"small-caps" | b"ultra-condensed" | b"extra-condensed" | b"condensed" | b"semi-condensed"
        | b"semi-expanded" | b"expanded" | b"extra-expanded" | b"ultra-expanded"
    )
}

#[rustfmt::skip]
fn is_size(word: &[u8]) -> bool {
    matches!(
        word,
        b"xx-small" | b"x-small" | b"small" | b"medium" | b"large" | b"x-large" | b"xx-large" | b"xxx-large"
        | b"smaller" | b"larger"
    )
}

#[rustfmt::skip]
fn is_unit(word: &[u8]) -> bool {
    matches!(
        word,
        b"" | b"%" | b"px" | b"pt" | b"pc" | b"em" | b"rem" | b"ex" | b"ch" | b"in" | b"cm" | b"mm" | b"q" | b"vw"
        | b"vh" | b"vmin" | b"vmax"
    )
}

fn has_size_and_family(text: &[u8]) -> bool {
    let is_mark = |index: usize, mark: u8| text[index] == mark && is_alone(text, index);
    let skip_spaces = |start: usize| (start..text.len()).find(|&index| !is_mark(index, b' ')).unwrap_or(text.len());
    let find_space = |start: usize| (start..text.len()).find(|&index| is_mark(index, b' ')).unwrap_or(text.len());
    let size_end = (0..text.len()).find(|&index| is_mark(index, b' ') || is_mark(index, b'/')).unwrap_or(text.len());
    let unit = digits_end(&text[..size_end]);
    if !is_size(&text[..size_end]) && (unit == 0 || !is_unit(&text[unit..size_end])) {
        return false;
    }
    let mut family = skip_spaces(size_end);
    if family < text.len() && is_mark(family, b'/') {
        let height_end = find_space(skip_spaces(family + 1));
        family = text.len().min(height_end + 1);
    }
    letter_at(text, family).is_some_and(|first| !is_number(first)) && !contains(&text[family..], b"var(")
}

fn digits_end(size: &[u8]) -> usize {
    let mut end = 0;
    while let Some(letter) = letter_at(size, end) {
        if !is_number(letter) && !(letter == '.' && is_alone(size, end)) {
            break;
        }
        end += letter.len_utf8();
        while let Some(mark) = letter_at(size, end).filter(|&letter| joins_the_last(letter)) {
            end += mark.len_utf8();
        }
    }
    end
}
