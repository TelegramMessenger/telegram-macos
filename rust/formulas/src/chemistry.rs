//! The plain forms of `\ce` of mhchem, rewritten as ordinary math: formulas, charges, coefficients and arrows.

const ARROWS: [(&str, &str, &str); 4] = [
    ("<=>", "\\rightleftharpoons ", "\\xrightleftharpoons"),
    ("<->", "\\longleftrightarrow ", "\\xleftrightarrow"),
    ("->", "\\longrightarrow ", "\\xrightarrow"),
    ("<-", "\\longleftarrow ", "\\xleftarrow"),
];

pub(crate) fn formula(source: &str) -> String {
    let mut out = String::from("\\mathrm{");
    let mut rest = source;
    let mut starts = true;
    while let Some(character) = rest.chars().next() {
        if let Some((written, plain, labelled)) = ARROWS.iter().find(|arrow| rest.starts_with(arrow.0)) {
            rest = &rest[written.len()..];
            if let Some((above, after)) = bracketed(rest) {
                let (below, after) = bracketed(after).map_or((None, after), |(below, after)| (Some(below), after));
                out.push_str(labelled);
                if let Some(below) = below {
                    out.extend(["[{\\ce{", below, "}}]"]);
                }
                out.extend(["{\\ce{", above, "}}"]);
                rest = after;
            } else {
                out.push_str(plain);
            }
            starts = true;
            continue;
        }
        let after = &rest[character.len_utf8()..];
        let stands_alone = starts && after.chars().next().is_none_or(char::is_whitespace);
        let mut length = character.len_utf8();
        let was_start = starts;
        starts = false;
        match character {
            _ if character.is_whitespace() => starts = true,
            '+' if was_start => {
                out.push('+');
                starts = true;
            }
            '+' => out.push_str("^{+}"),
            '-' if was_start => out.push('-'),
            '-' if after.starts_with(|next: char| next.is_alphanumeric() || next == '(') => out.push_str("{-}"),
            '-' => out.push_str("^{-}"),
            '=' if !was_start => out.push_str("{=}"),
            '#' => out.push_str("{\\equiv}"),
            '*' | '.' => {
                out.push_str("\\cdot ");
                starts = true;
            }
            '^' if stands_alone => out.push_str("\\uparrow "),
            'v' if stands_alone => out.push_str("\\downarrow "),
            '^' | '_' => {
                let (script, used) = script(after);
                out.push(character);
                out.extend(["{", script, "}"]);
                length += used;
            }
            '0'..='9' => {
                let is_part = |next: char| next.is_ascii_digit() || was_start && (next == '.' || next == '/');
                length = rest.find(|next| !is_part(next)).unwrap_or(rest.len());
                if was_start {
                    out.push_str(&rest[..length]);
                    let next = rest[length..].trim_start();
                    if next.starts_with(|next: char| next.is_alphabetic() || next == '(' || next == '[') {
                        out.push_str("\\,");
                        length = rest.len() - next.len();
                    }
                } else {
                    out.extend(["_{", &rest[..length], "}"]);
                }
            }
            '{' => {
                length = super::builtin::group(rest).map_or(1, |(_, length)| length);
                out.push_str(&rest[..length]);
            }
            '$' => match after.find('$') {
                Some(end) => {
                    out.extend(["{", &after[..end], "}"]);
                    length += end + 1;
                }
                None => out.push('$'),
            },
            '\\' => {
                length = super::builtin::control_sequence(rest).1;
                out.push_str(&rest[..length]);
            }
            _ => out.push(character),
        }
        rest = &rest[length..];
    }
    out.push('}');
    out
}

fn bracketed(text: &str) -> Option<(&str, &str)> {
    let inside = text.strip_prefix('[')?;
    let end = super::builtin::closing(inside, '[', ']')?;
    Some((&inside[..end], &inside[end + 1..]))
}

/// The text of the script after `^` or `_` and the bytes that it takes.
fn script(text: &str) -> (&str, usize) {
    if let Some(found) = super::builtin::group(text) {
        return found;
    }
    let digits = text.find(|next: char| !next.is_ascii_digit()).unwrap_or(text.len());
    let signed = text[digits..].chars().next().filter(|next| *next == '+' || *next == '-');
    let mut length = digits + signed.map_or(0, char::len_utf8);
    if length == 0 {
        length = text.chars().next().map_or(0, char::len_utf8);
    }
    (&text[..length], length)
}
