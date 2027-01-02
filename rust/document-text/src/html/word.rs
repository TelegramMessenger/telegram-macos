//! Labels that Word writes in front of its list paragraphs.

pub(super) const LONGEST_LABEL: usize = 12;

fn has(raw: &[u8], name: &[u8]) -> Option<usize> {
    raw.windows(name.len()).position(|part| part.eq_ignore_ascii_case(name))
}

/// The `level` of `mso-list:l0 level2 lfo1`.
pub(super) fn level(raw: &[u8]) -> Option<usize> {
    let rest = &raw[has(raw, b"mso-list:")? + 9..];
    let rest = &rest[has(rest, b"level")? + 5..];
    let digits = rest.iter().take_while(|byte| byte.is_ascii_digit()).take(2);
    let level = digits.fold(0, |level, digit| level * 10 + usize::from(digit - b'0'));
    (level > 0).then_some(level)
}

/// The span holding the bullet or number, `style="mso-list:Ignore"`.
pub(super) fn is_label(raw: &[u8]) -> bool {
    let Some(start) = has(raw, b"mso-list:") else { return false };
    let value = &raw[start + 9..];
    let value = &value[value.iter().take_while(|byte| byte.is_ascii_whitespace()).count()..];
    value.len() >= 6 && value[..6].eq_ignore_ascii_case(b"ignore")
}

/// The text the reader shows in place of the label: a symbol font bullet becomes a real bullet,
/// the filler spaces shrink to one and nested levels are indented.
pub(super) fn label(text: &[u8], level: usize) -> Option<String> {
    let text = str::from_utf8(text).ok()?;
    let text = text.trim_matches(|letter: char| letter.is_whitespace() || letter == '\u{200b}');
    if text.is_empty() || text.chars().count() > LONGEST_LABEL {
        return None;
    }
    let shown = match text {
        "\u{b7}" | "\u{f0b7}" | "\u{2022}" => "\u{2022}",
        "o" | "\u{25e6}" => "\u{25e6}",
        "\u{a7}" | "\u{f0a7}" | "\u{25aa}" => "\u{25aa}",
        "\u{d8}" | "\u{f0d8}" => "\u{27a2}",
        "\u{fc}" | "\u{f0fc}" => "\u{2713}",
        "\u{f0a8}" => "\u{2610}",
        "\u{f0fd}" => "\u{2612}",
        "\u{f0fe}" => "\u{2611}",
        other => other,
    };
    Some(format!("{:indent$}{shown} ", "", indent = 2 * (level - 1).min(8)))
}

/// The span of a Wingdings character, `style="mso-symbol-font-family:Wingdings"`.
pub(super) fn is_symbol(raw: &[u8]) -> bool {
    let Some(start) = has(raw, b"mso-symbol-font-family:") else { return false };
    let value = raw[start + 23..].trim_ascii_start();
    value.len() > 9 && value[..9].eq_ignore_ascii_case(b"wingdings") && b";'\"".contains(&value[9])
}

/// The characters that look like the Wingdings ones Word types for `:)`, `-->` and check boxes.
pub(super) fn symbols(text: &[u8]) -> Option<String> {
    let letters = str::from_utf8(text).ok()?.trim_matches(|letter: char| letter.is_ascii_whitespace());
    let shown = letters.chars().map(|letter| {
        Some(match u32::from(letter) & !0xf000 {
            0x4a => '\u{263a}',
            0x4b => '\u{1f610}',
            0x4c => '\u{2639}',
            0xa8 => '\u{2610}',
            0xdf | 0xe7 => '\u{2190}',
            0xe0 | 0xe8 => '\u{2192}',
            0xf3 => '\u{2194}',
            0xfc => '\u{2713}',
            0xfd => '\u{2612}',
            0xfe => '\u{2611}',
            _ => return None,
        })
    });
    shown.collect::<Option<String>>().filter(|shown| !shown.is_empty())
}

/// The block at the end of a document that holds its comments, `style="mso-element:comment-list"`.
pub(super) fn is_comment_list(raw: &[u8]) -> bool {
    has(raw, b"mso-element:comment-list").is_some()
}

/// The span at the place of a comment, which Word fills with initials in brackets.
pub(super) fn is_comment_mark(class: &[u8]) -> bool {
    class == b"MsoCommentReference"
}

/// The count of `style="mso-tab-count:2"`, a span of filler spaces that stands for tab characters.
pub(super) fn tabs(raw: &[u8]) -> Option<usize> {
    let rest = &raw[has(raw, b"mso-tab-count:")? + 14..];
    let rest = &rest[rest.iter().take_while(|byte| byte.is_ascii_whitespace()).count()..];
    let digits = rest.iter().take_while(|byte| byte.is_ascii_digit()).take(2);
    let count = digits.fold(0, |count, digit| count * 10 + usize::from(digit - b'0'));
    (count > 0).then_some(count)
}

pub(super) fn is_filler(text: &str) -> bool {
    text.chars().all(|letter| letter.is_whitespace() || letter == '\u{200b}')
}
