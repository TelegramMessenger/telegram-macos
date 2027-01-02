//! Commands of packages such as `physics` that are only shorthand for other commands. They are rewritten in the text
//! before it is read, so the reader never sees them. The text comes from other people's messages, so every step is
//! limited and the arithmetic is checked before anything is appended.

use std::borrow::Cow;

use crate::reader::ErrorCode;

/// Uses of these commands in one formula.
pub(crate) const MAXIMUM_USES: usize = 4096;
/// These commands inside the arguments of these commands.
pub(crate) const MAXIMUM_DEPTH: usize = 16;
/// The text after all uses, in bytes.
pub(crate) const MAXIMUM_EXPANDED_BYTES: usize = 1 << 20;
/// Bytes that are looked at in all, counting every pass over an argument.
pub(crate) const MAXIMUM_WORK: usize = 1 << 23;

pub(crate) type Refusal = (ErrorCode, &'static str);

#[rustfmt::skip]
const NAMES: &[&str] = &[
    "genfrac", "abs", "norm", "order", "qty", "expval", "ev", "vev", "comm", "acomm", "ketbra", "mel", "grad", "curl", "laplacian",
    "divergence", "tr", "Tr", "rank", "erf", "Res", "PV", "ce", "dd", "dv", "pdv", "vb", "va", "vu", "eval", "num",
    "si", "unit", "SI", "nicefrac", "sfrac", "TeX", "LaTeX", "KaTeX", "Bra", "Ket", "Braket", "set", "Set",
];

/// Returns the text with every use of a command of these packages replaced by what it stands for.
pub(crate) fn expand(source: &str) -> Result<Cow<'_, str>, Refusal> {
    if !uses(source) {
        return Ok(Cow::Borrowed(source));
    }
    let mut expander = Expander { uses: 0, work: 0 };
    let mut out = String::new();
    expander.run(source, 0, &mut out)?;
    Ok(Cow::Owned(out))
}

fn uses(source: &str) -> bool {
    let mut rest = source;
    while let Some(at) = rest.find('\\') {
        rest = &rest[at + 1..];
        let word = rest.bytes().take_while(u8::is_ascii_alphabetic).count();
        if NAMES.contains(&&rest[..word]) {
            return true;
        }
        rest = rest.strip_prefix('\\').unwrap_or(rest);
    }
    false
}

fn too_complex() -> Refusal {
    (ErrorCode::TooComplex, "Too many or too large uses of commands")
}

fn missing() -> Refusal {
    (ErrorCode::CharacterNotFound, "Missing argument")
}

fn ends_in_control_word(text: &str) -> bool {
    let letters = text.bytes().rev().take_while(u8::is_ascii_alphabetic).count();
    if letters == 0 {
        return false;
    }
    let before = &text.as_bytes()[..text.len() - letters];
    before.iter().rev().take_while(|byte| **byte == b'\\').count() % 2 == 1
}

/// The control sequence at the start of `text`: a backslash with letters or with one other character.
pub(crate) fn control_sequence(text: &str) -> (&str, usize) {
    let Some(after) = text.strip_prefix('\\') else { return ("", 0) };
    let letters = after.bytes().take_while(u8::is_ascii_alphabetic).count();
    let length = if letters > 0 { 1 + letters } else { 1 + after.chars().next().map_or(0, char::len_utf8) };
    (&text[..length], length)
}

/// The inside of the braces at the start of `text` and the bytes up to after the closing brace.
pub(crate) fn group(text: &str) -> Option<(&str, usize)> {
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

/// The text after a command, from which its arguments are taken one by one.
struct Arguments<'t> {
    text: &'t str,
    used: usize,
}

impl<'t> Arguments<'t> {
    fn rest(&self) -> &'t str {
        &self.text[self.used..]
    }

    fn skip_spaces(&mut self) {
        self.used = self.text.len() - self.rest().trim_start().len();
    }

    /// Takes `character` when it is the next one.
    fn takes(&mut self, character: char) -> bool {
        let rest = self.rest();
        if rest.starts_with(character) {
            self.used += character.len_utf8();
            return true;
        }
        false
    }

    /// A braced group after spaces, if one is next.
    fn group(&mut self) -> Result<Option<&'t str>, Refusal> {
        let before = self.used;
        self.skip_spaces();
        let rest = self.rest();
        if !rest.starts_with('{') {
            self.used = before;
            return Ok(None);
        }
        let (inside, length) = group(rest).ok_or((ErrorCode::MismatchedBraces, "Missing closing brace"))?;
        self.used += length;
        Ok(Some(inside))
    }

    /// The inside of the brackets after spaces, if they are next.
    fn option(&mut self) -> Result<Option<&'t str>, Refusal> {
        let before = self.used;
        self.skip_spaces();
        if !self.takes('[') {
            self.used = before;
            return Ok(None);
        }
        let rest = self.rest();
        let end = closing(rest, '[', ']').ok_or((ErrorCode::MismatchedBraces, "Missing closing delimiter"))?;
        self.used += end + 1;
        Ok(Some(&rest[..end]))
    }

    /// A braced group or a single token after spaces.
    fn required(&mut self) -> Result<&'t str, Refusal> {
        if let Some(inside) = self.group()? {
            return Ok(inside);
        }
        self.skip_spaces();
        let rest = self.rest();
        let length = match rest.chars().next() {
            None | Some('}') => return Err(missing()),
            Some('\\') => control_sequence(rest).1,
            Some(character) => character.len_utf8(),
        };
        self.used += length;
        Ok(&rest[..length])
    }
}

struct Expander {
    uses: usize,
    work: usize,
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
        if depth > MAXIMUM_DEPTH {
            return Err((ErrorCode::NestingTooDeep, "Commands are nested too deeply"));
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
            let mut arguments = Arguments { text: &text[at..], used: 0 };
            let replacement = if NAMES.contains(&name.trim_start_matches('\\')) {
                self.uses += 1;
                if self.uses > MAXIMUM_USES {
                    return Err(too_complex());
                }
                self.apply(name.trim_start_matches('\\'), &mut arguments)?
            } else {
                None
            };
            match replacement {
                Some(body) => {
                    at += arguments.used;
                    let mut inner = String::new();
                    self.run(&body, depth + 1, &mut inner)?;
                    self.append(out, &inner)?;
                }
                None => self.append(out, name)?,
            }
        }
        Ok(())
    }

    fn apply(&mut self, name: &str, arguments: &mut Arguments) -> Result<Option<String>, Refusal> {
        let body = match name {
            "abs" | "norm" => {
                let (open, close) = if name == "abs" { ("|", "|") } else { ("\\Vert ", "\\Vert ") };
                let starred = arguments.takes('*');
                let inside = arguments.required()?;
                if starred {
                    format!("{open}{inside}{close}")
                } else {
                    format!("\\left{open}{inside}\\right{close}")
                }
            }
            "order" => {
                let starred = arguments.takes('*');
                let inside = arguments.required()?;
                if starred { format!("\\mathcal{{O}}({inside})") } else { format!("\\mathcal{{O}}\\left({inside}\\right)") }
            }
            "num" => {
                arguments.option()?;
                crate::units::number(arguments.required()?)
            }
            "si" | "unit" => {
                arguments.option()?;
                let Some(unit) = crate::units::unit(arguments.required()?) else { return Ok(None) };
                unit
            }
            "SI" => return quantity(arguments),
            "qty" => {
                let rest = arguments.rest();
                let (open, close) = match rest.chars().next() {
                    Some('(') => ('(', ')'),
                    Some('[') => ('[', ']'),
                    Some('|') => ('|', '|'),
                    _ => return quantity(arguments),
                };
                let inside = &rest[1..];
                let end = closing(inside, open, close).ok_or((ErrorCode::MismatchedBraces, "Missing closing delimiter"))?;
                arguments.used += 2 + end;
                format!("\\left{open}{}\\right{close}", &inside[..end])
            }
            "genfrac" => {
                let (left, right) = (arguments.required()?, arguments.required()?);
                let (thickness, style) = (arguments.required()?.trim(), arguments.required()?.trim());
                let (numerator, denominator) = (arguments.required()?, arguments.required()?);
                let amount = thickness.trim_end_matches(|character: char| character.is_ascii_alphabetic()).trim_end();
                let mut body = if thickness.is_empty() {
                    format!("\\frac{{{numerator}}}{{{denominator}}}")
                } else if amount.parse() == Ok(0.0) {
                    format!("{{{{{numerator}}}\\atop{{{denominator}}}}}")
                } else {
                    return Ok(None);
                };
                if !left.trim().is_empty() || !right.trim().is_empty() {
                    let side = |side: &str| if side.trim().is_empty() { ".".to_owned() } else { side.trim().to_owned() };
                    body = format!("\\left{}{body}\\right{}", side(left), side(right));
                }
                let style = match style {
                    "" => return Ok(Some(body)),
                    "0" => "\\displaystyle",
                    "1" => "\\textstyle",
                    "2" => "\\scriptstyle",
                    "3" => "\\scriptscriptstyle",
                    _ => return Ok(None),
                };
                format!("{{{style} {body}}}")
            }
            "expval" | "ev" => {
                let starred = arguments.takes('*');
                let inside = arguments.required()?;
                let state = arguments.group()?;
                match (state, starred) {
                    (None, false) => format!("\\left\\langle {inside}\\right\\rangle"),
                    (None, true) => format!("\\langle {inside}\\rangle "),
                    (Some(state), false) => format!("\\left\\langle {state}\\middle|{inside}\\middle|{state}\\right\\rangle"),
                    (Some(state), true) => format!("\\langle {state}|{inside}|{state}\\rangle "),
                }
            }
            "vev" => {
                let starred = arguments.takes('*');
                let inside = arguments.required()?;
                if starred { format!("\\langle 0|{inside}|0\\rangle ") } else { format!("\\left\\langle 0\\middle|{inside}\\middle|0\\right\\rangle") }
            }
            "comm" | "acomm" => {
                let first = arguments.required()?;
                let second = arguments.required()?;
                let (open, close) = if name == "comm" { ("[", "]") } else { ("\\{", "\\}") };
                format!("\\left{open}{first},{second}\\right{close}")
            }
            "Bra" => format!("\\left\\langle {}\\right|", arguments.required()?),
            "Ket" => format!("\\left|{}\\right\\rangle", arguments.required()?),
            "Braket" => {
                let bar = "\\,\\middle\\vert\\,";
                let inside = with_bars(arguments.required()?, bar, bar, false);
                format!("\\left\\langle {inside}\\right\\rangle")
            }
            "Set" => {
                let (bar, double) = ("\\;\\middle\\vert\\;", "\\;\\middle\\Vert\\;");
                let inside = with_bars(arguments.required()?, bar, double, true);
                format!("\\left\\{{\\:{inside}\\:\\right\\}}")
            }
            "set" => format!("\\{{\\,{}\\,\\}}", with_bars(arguments.required()?, "\\mid ", "\\|", true)),
            "nicefrac" | "sfrac" => {
                arguments.option()?;
                let numerator = arguments.required()?;
                let denominator = arguments.required()?;
                format!("{{{{}}^{{{numerator}}}\\!/_{{{denominator}}}}}")
            }
            "ketbra" => {
                let first = arguments.required()?;
                let second = arguments.group()?.unwrap_or(first);
                format!("\\left|{first}\\right\\rangle\\left\\langle {second}\\right|")
            }
            "mel" => {
                let left = arguments.required()?;
                let middle = arguments.required()?;
                let right = arguments.group()?.unwrap_or(left);
                format!("\\left\\langle {left}\\middle|{middle}\\middle|{right}\\right\\rangle")
            }
            "dd" => {
                let order = arguments.option()?.map_or(String::new(), |order| format!("^{{{order}}}"));
                let variable = arguments.group()?.unwrap_or_default();
                format!("\\,\\mathrm{{d}}{order}{{{variable}}}")
            }
            "dv" | "pdv" => {
                let letter = if name == "dv" { "\\mathrm{d}" } else { "\\partial " };
                let is_inline = arguments.takes('*');
                let order = arguments.option()?;
                let first = arguments.required()?;
                let second = arguments.group()?;
                let third = if name == "pdv" && second.is_some() { arguments.group()? } else { None };
                let power = order.map_or(String::new(), |order| format!("^{{{order}}}"));
                let (function, top, bottom) = match (second, third) {
                    (None, _) => ("", power.clone(), format!("{letter}{{{first}}}{power}")),
                    (Some(second), None) => (first, power.clone(), format!("{letter}{{{second}}}{power}")),
                    (Some(second), Some(third)) => {
                        (first, "^{2}".to_owned(), format!("{letter}{{{second}}}{letter}{{{third}}}"))
                    }
                };
                if is_inline {
                    format!("{letter}{top}{{{function}}}/{bottom}")
                } else {
                    format!("\\frac{{{letter}{top}{{{function}}}}}{{{bottom}}}")
                }
            }
            "vb" => {
                let font = if arguments.takes('*') { "boldsymbol" } else { "mathbf" };
                format!("\\{font}{{{}}}", arguments.required()?)
            }
            "va" | "vu" => {
                let accent = if name == "va" { "vec" } else { "hat" };
                let font = if arguments.takes('*') { "boldsymbol" } else { "mathbf" };
                format!("\\{accent}{{\\{font}{{{}}}}}", arguments.required()?)
            }
            "eval" => {
                arguments.takes('*');
                let inside = arguments.required()?;
                format!("\\left.{inside}\\right|")
            }
            "grad" => "\\nabla ".to_owned(),
            "curl" => "\\nabla\\times ".to_owned(),
            "laplacian" => "\\nabla^2 ".to_owned(),
            "divergence" => "\\nabla\\cdot ".to_owned(),
            "tr" | "Tr" | "rank" | "erf" | "Res" | "PV" => format!("\\operatorname{{{name}}}"),
            "TeX" | "LaTeX" | "KaTeX" => format!("\\text{{{name}}}"),
            "ce" => crate::chemistry::formula(arguments.required()?),
            _ => return Ok(None),
        };
        Ok(Some(body))
    }
}

/// Returns the text with the bars that are in no braces of their own replaced, as the `braket` package does.
fn with_bars(text: &str, bar: &str, double: &str, only_first: bool) -> String {
    let mut out = String::new();
    let mut depth = 0usize;
    let mut at = 0;
    while let Some(character) = text[at..].chars().next() {
        let rest = &text[at..];
        let mut length = if character == '\\' { control_sequence(rest).1 } else { character.len_utf8() };
        let replacement = match &rest[..length] {
            "{" => {
                depth += 1;
                None
            }
            "}" => {
                depth = depth.saturating_sub(1);
                None
            }
            "|" if depth == 0 && rest[1..].starts_with('|') => {
                length = 2;
                Some(double)
            }
            "|" if depth == 0 => Some(bar),
            "\\|" if depth == 0 => Some(double),
            _ => None,
        };
        out.push_str(replacement.unwrap_or(&rest[..length]));
        at += length;
        if only_first && replacement.is_some() {
            out.push_str(&text[at..]);
            break;
        }
    }
    out
}

/// A number with its unit, `{9.8}{m/s^2}` of siunitx.
fn quantity(arguments: &mut Arguments) -> Result<Option<String>, Refusal> {
    arguments.option()?;
    let Some(value) = arguments.group()? else { return Ok(None) };
    let Some(unit) = arguments.group()?.and_then(crate::units::unit) else { return Ok(None) };
    Ok(Some(format!("{}\\,{unit}", crate::units::number(value))))
}

/// The length of the text before the delimiter `close` that closes a delimiter `open` which was just taken.
pub(crate) fn closing(text: &str, open: char, close: char) -> Option<usize> {
    let mut depth = 0usize;
    let mut braces = 0usize;
    let mut characters = text.char_indices();
    while let Some((at, character)) = characters.next() {
        match character {
            '\\' => {
                characters.next();
            }
            '{' => braces += 1,
            '}' => braces = braces.saturating_sub(1),
            _ if braces > 0 => {}
            _ if character == close && depth == 0 => return Some(at),
            _ if character == close => depth -= 1,
            _ if character == open && open != close => depth += 1,
            _ => {}
        }
    }
    None
}
