//! Definitions written by the author of a formula: `\newcommand`, `\renewcommand`, `\providecommand`, `\def`,
//! `\gdef`, `\let` and `\DeclareMathOperator`. They are expanded in the text before it is read, so the reader
//! never sees them. The text comes from other people's messages, so every step is limited.

use std::borrow::Cow;
use std::collections::HashMap;

use crate::reader::ErrorCode;

/// Definitions in one formula.
pub(crate) const MAXIMUM_DEFINITIONS: usize = 64;
/// The body of one definition in bytes.
pub(crate) const MAXIMUM_BODY: usize = 4096;
/// Macros inside the bodies of macros.
pub(crate) const MAXIMUM_MACRO_DEPTH: usize = 16;
/// Uses of macros in one formula.
pub(crate) const MAXIMUM_USES: usize = 4096;
/// The text after all uses, in bytes.
pub(crate) const MAXIMUM_EXPANDED_BYTES: usize = 1 << 20;
/// Bytes that are looked at in all, counting every pass over an argument or a body.
pub(crate) const MAXIMUM_WORK: usize = 1 << 23;

pub(crate) type Refusal = (ErrorCode, &'static str);

const DEFINING: [&str; 8] =
    ["newcommand", "renewcommand", "providecommand", "def", "gdef", "let", "DeclareMathOperator", "DeclareMathOperator*"];

#[derive(Clone)]
struct Macro {
    arguments: usize,
    default: Option<String>,
    body: String,
}

struct Expander {
    macros: HashMap<String, Macro>,
    uses: usize,
    work: usize,
}

/// Returns the text with every definition removed and every use of a defined macro replaced by its body.
pub(crate) fn expand(source: &str) -> Result<Cow<'_, str>, Refusal> {
    if !defines(source) {
        return Ok(Cow::Borrowed(source));
    }
    let mut expander = Expander { macros: HashMap::new(), uses: 0, work: 0 };
    let mut out = String::new();
    expander.run(source, 0, &mut out)?;
    Ok(Cow::Owned(out))
}

fn defines(source: &str) -> bool {
    let mut rest = source;
    while let Some(at) = rest.find('\\') {
        rest = &rest[at + 1..];
        let word = rest.bytes().take_while(u8::is_ascii_alphabetic).count();
        if DEFINING.contains(&&rest[..word]) {
            return true;
        }
        rest = rest.strip_prefix('\\').unwrap_or(rest);
    }
    false
}

fn ends_in_control_word(text: &str) -> bool {
    let letters = text.bytes().rev().take_while(u8::is_ascii_alphabetic).count();
    if letters == 0 {
        return false;
    }
    let before = &text.as_bytes()[..text.len() - letters];
    before.iter().rev().take_while(|byte| **byte == b'\\').count() % 2 == 1
}

fn too_complex() -> Refusal {
    (ErrorCode::TooComplex, "Too many or too large definitions")
}

impl Expander {
    fn spend(&mut self, bytes: usize) -> Result<(), Refusal> {
        self.work = self.work.checked_add(bytes).filter(|work| *work <= MAXIMUM_WORK).ok_or_else(too_complex)?;
        Ok(())
    }

    fn append(&mut self, out: &mut String, piece: &str) -> Result<(), Refusal> {
        let separated = ends_in_control_word(out) && piece.starts_with(|character: char| character.is_ascii_alphabetic());
        let length = out.len().checked_add(piece.len()).and_then(|length| length.checked_add(usize::from(separated)));
        if length.is_none_or(|length| length > MAXIMUM_EXPANDED_BYTES) {
            return Err(too_complex());
        }
        if separated {
            out.push(' ');
        }
        out.push_str(piece);
        Ok(())
    }

    fn run(&mut self, text: &str, depth: usize, out: &mut String) -> Result<(), Refusal> {
        if depth > MAXIMUM_MACRO_DEPTH {
            return Err((ErrorCode::NestingTooDeep, "Definitions use each other too deeply"));
        }
        self.spend(text.len())?;
        let mut at = 0;
        while at < text.len() {
            let rest = &text[at..];
            let next = rest.find(['\\', '%']).unwrap_or(rest.len());
            self.append(out, &rest[..next])?;
            at += next;
            let rest = &text[at..];
            if rest.is_empty() {
                break;
            }
            if rest.starts_with('%') {
                let end = rest.find('\n').unwrap_or(rest.len());
                self.append(out, &rest[..end])?;
                at += end;
                continue;
            }
            let (name, length) = control_sequence(rest);
            at += length;
            let after = &text[at..];
            if let Some(arrived) = self.defines_at(name, after)? {
                at += arrived;
                continue;
            }
            match self.macros.get(name).cloned() {
                Some(found) => {
                    self.uses += 1;
                    if self.uses > MAXIMUM_USES {
                        return Err(too_complex());
                    }
                    let (arguments, used) = self.arguments(&found, after)?;
                    let body = self.substitute(&found.body, found.arguments, &arguments)?;
                    at += used;
                    let mut inner = String::new();
                    self.run(&body, depth + 1, &mut inner)?;
                    self.append(out, &inner)?;
                    if ends_in_control_word(out) {
                        self.append(out, " ")?;
                    }
                }
                None => {
                    let piece = &text[at - length..at];
                    self.append(out, piece)?;
                }
            }
        }
        Ok(())
    }

    fn arguments(&mut self, found: &Macro, after: &str) -> Result<(Vec<String>, usize), Refusal> {
        let mut values = Vec::new();
        let mut used = 0;
        if found.arguments > 0 && after.trim_start().starts_with('[') && found.default.is_some() {
            let rest = after.trim_start();
            let start = after.len() - rest.len();
            let end = rest.find(']').ok_or((ErrorCode::MismatchedBraces, "Missing ]"))?;
            values.push(rest[1..end].to_owned());
            used = start + end + 1;
        } else if let Some(default) = &found.default {
            values.push(default.clone());
        }
        while values.len() < found.arguments {
            let rest = &after[used..];
            let trimmed = rest.trim_start();
            let start = rest.len() - trimmed.len();
            let (value, length) = match trimmed.chars().next() {
                None => return Err((ErrorCode::CharacterNotFound, "Missing argument of a definition")),
                Some('{') => {
                    let (inside, length) = group(trimmed).ok_or((ErrorCode::MismatchedBraces, "Missing closing brace"))?;
                    (inside, length)
                }
                Some('\\') => {
                    let (name, length) = control_sequence(trimmed);
                    (name, length)
                }
                Some('}') => return Err((ErrorCode::CharacterNotFound, "Missing argument of a definition")),
                Some(character) => (&trimmed[..character.len_utf8()], character.len_utf8()),
            };
            self.spend(length)?;
            values.push(value.to_owned());
            used += start + length;
        }
        Ok((values, used))
    }

    fn substitute(&mut self, body: &str, count: usize, values: &[String]) -> Result<String, Refusal> {
        self.spend(body.len())?;
        let mut out = String::new();
        let mut rest = body;
        while let Some(at) = rest.find('#') {
            if rest.as_bytes()[..at].iter().rev().take_while(|&&byte| byte == b'\\').count() % 2 == 1 {
                self.append(&mut out, &rest[..at + 1])?;
                rest = &rest[at + 1..];
                continue;
            }
            self.append(&mut out, &rest[..at])?;
            let after = &rest[at + 1..];
            match after.bytes().next() {
                Some(b'#') => {
                    self.append(&mut out, "#")?;
                    rest = &after[1..];
                }
                Some(digit @ b'1'..=b'9') if usize::from(digit - b'0') <= count => {
                    let value = &values[usize::from(digit - b'0') - 1];
                    self.spend(value.len())?;
                    self.append(&mut out, value)?;
                    rest = &after[1..];
                }
                _ => return Err((ErrorCode::InvalidCommand, "Invalid parameter in a definition")),
            }
        }
        self.append(&mut out, rest)?;
        Ok(out)
    }

    /// Reads a definition that starts after the command `name` and stores it. Returns the bytes it used.
    fn defines_at(&mut self, name: &str, after: &str) -> Result<Option<usize>, Refusal> {
        let command = name.trim_start_matches('\\');
        if !DEFINING.iter().any(|defining| command == *defining) {
            return Ok(None);
        }
        let takes_star = matches!(command, "newcommand" | "renewcommand" | "providecommand" | "DeclareMathOperator");
        let (starred, skipped) = if takes_star && after.starts_with('*') { (true, 1) } else { (false, 0) };
        let mut used = skipped;
        let refused = || (ErrorCode::InvalidCommand, "Unsupported definition");
        if self.macros.len() >= MAXIMUM_DEFINITIONS {
            return Err(too_complex());
        }
        let rest = &after[used..];
        let target = |text: &str| -> Result<(String, usize), Refusal> {
            let trimmed = text.trim_start();
            let start = text.len() - trimmed.len();
            let (inside, length) = match trimmed.strip_prefix('{') {
                Some(_) => {
                    let (inside, length) = group(trimmed).ok_or_else(refused)?;
                    (inside.trim(), length)
                }
                None => {
                    let (word, length) = control_sequence(trimmed);
                    (word, length)
                }
            };
            if !inside.starts_with('\\') || inside.len() < 2 || control_sequence(inside).1 != inside.len() {
                return Err(refused());
            }
            Ok((inside.to_owned(), start + length))
        };
        let definition = match command {
            "newcommand" | "renewcommand" | "providecommand" => {
                let (macro_name, length) = target(rest)?;
                used += length;
                let mut arguments = 0;
                let mut default = None;
                let mut rest = after[used..].trim_start();
                used = after.len() - rest.len();
                if let Some(inside) = rest.strip_prefix('[') {
                    let end = inside.find(']').ok_or_else(refused)?;
                    arguments = inside[..end].trim().parse::<usize>().ok().filter(|count| *count <= 9).ok_or_else(refused)?;
                    rest = inside[end + 1..].trim_start();
                    if let Some(inside) = rest.strip_prefix('[') {
                        let end = inside.find(']').ok_or_else(refused)?;
                        default = Some(inside[..end].to_owned());
                        rest = inside[end + 1..].trim_start();
                    }
                    used = after.len() - rest.len();
                }
                if !rest.starts_with('{') {
                    return Err(refused());
                }
                let (body, length) = group(rest).ok_or_else(refused)?;
                used += length;
                (macro_name, Macro { arguments, default, body: body.to_owned() })
            }
            "def" | "gdef" => {
                let (macro_name, length) = target(rest)?;
                used += length;
                let mut arguments = 0;
                let mut rest = &after[used..];
                while let Some(stripped) = rest.strip_prefix('#') {
                    let digit = stripped.bytes().next().filter(|digit| (b'1'..=b'9').contains(digit)).ok_or_else(refused)?;
                    if usize::from(digit - b'0') != arguments + 1 {
                        return Err(refused());
                    }
                    arguments += 1;
                    rest = &stripped[1..];
                }
                used = after.len() - rest.len();
                let rest = rest.trim_start();
                if !rest.starts_with('{') {
                    return Err(refused());
                }
                let spaces = after.len() - used - rest.len();
                let (body, length) = group(rest).ok_or_else(refused)?;
                used += spaces + length;
                (macro_name, Macro { arguments, default: None, body: body.to_owned() })
            }
            "let" => {
                let (macro_name, length) = target(rest)?;
                used += length;
                let rest = after[used..].trim_start();
                let rest = rest.strip_prefix('=').map_or(rest, str::trim_start);
                used = after.len() - rest.len();
                let (original, length) = control_sequence(rest);
                if !original.starts_with('\\') || original.len() < 2 {
                    return Err(refused());
                }
                used += length;
                (macro_name, Macro { arguments: 0, default: None, body: original.to_owned() })
            }
            _ => {
                let (macro_name, length) = target(rest)?;
                used += length;
                let rest = after[used..].trim_start();
                used = after.len() - rest.len();
                let (body, length) = group(rest).ok_or_else(refused)?;
                used += length;
                let star = if starred && command == "DeclareMathOperator" { "*" } else { "" };
                (macro_name, Macro { arguments: 0, default: None, body: format!("\\operatorname{star}{{{body}}}") })
            }
        };
        self.spend(used)?;
        let (macro_name, macro_) = definition;
        if macro_.body.len() > MAXIMUM_BODY {
            return Err(too_complex());
        }
        let keep = command == "providecommand" && self.macros.contains_key(&macro_name);
        if !keep {
            self.macros.insert(macro_name, macro_);
        }
        Ok(Some(used))
    }
}

/// The control sequence at the start of `text`: a backslash with letters or with one other character.
fn control_sequence(text: &str) -> (&str, usize) {
    let Some(after) = text.strip_prefix('\\') else { return ("", 0) };
    let letters = after.bytes().take_while(u8::is_ascii_alphabetic).count();
    let length = if letters > 0 { 1 + letters } else { 1 + after.chars().next().map_or(0, char::len_utf8) };
    (&text[..length], length)
}

/// The inside of the braces at the start of `text` and the bytes up to after the closing brace.
fn group(text: &str) -> Option<(&str, usize)> {
    let inside = text.strip_prefix('{')?;
    let mut depth = 0usize;
    let mut characters = inside.char_indices();
    while let Some((at, character)) = characters.next() {
        match character {
            '\\' => {
                characters.next();
            }
            '{' => depth += 1,
            '}' if depth == 0 => return Some((&inside[..at], at + 2)),
            '}' => depth -= 1,
            _ => {}
        }
    }
    None
}
