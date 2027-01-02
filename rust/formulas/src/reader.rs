use std::borrow::Cow;
use std::num::NonZeroU32;

use crate::clusters::sorts_within;
use crate::builtin;
use crate::commands::{self, Command};
use crate::formula::*;
use crate::macros;
use telegram_characters::{cluster_end, joins_the_next};

pub const MAXIMUM_DEPTH: u32 = 64;
pub const MAXIMUM_CELLS: u32 = 100_000;
pub const MAXIMUM_ATOMS: usize = 1 << 18;
pub const MAXIMUM_BYTES: usize = 1 << 24;
const LONGEST_SPACE: f64 = 1800.0;
const UNITS: [(&str, f64); 9] = [
    ("mu", 1.0),
    ("em", 18.0),
    ("ex", 7.75),
    ("pt", 1.8),
    ("bp", 1.807),
    ("pc", 21.6),
    ("mm", 5.121),
    ("cm", 51.21),
    ("in", 130.1),
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ErrorCode {
    MismatchedBraces = 1,
    InvalidCommand = 2,
    CharacterNotFound = 3,
    MissingDelimiter = 4,
    InvalidDelimiter = 5,
    MissingRight = 6,
    MissingLeft = 7,
    InvalidEnvironment = 8,
    MissingBegin = 10,
    MissingEnd = 11,
    InvalidColumnCount = 12,
    InvalidLimits = 14,
    NestingTooDeep = 15,
    InvalidTableState = 16,
    TableTooLarge = 17,
    TooLong = 18,
    TooComplex = 19,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Error {
    pub code: ErrorCode,
    pub message: Cow<'static, str>,
}

type Fallible<T> = Result<T, Box<Error>>;

fn error(code: ErrorCode, message: impl Into<Cow<'static, str>>) -> Box<Error> {
    Box::new(Error { code, message: message.into() })
}

pub fn read(latex: &str) -> Result<Formula, Error> {
    read_checking_lines(latex).map(|(formula, _)| formula).map_err(|error| *error)
}

pub fn read_for_authoring(latex: &str) -> Option<Formula> {
    match read_checking_lines(latex) {
        Ok((formula, false)) => Some(formula),
        _ => None,
    }
}

fn read_checking_lines(latex: &str) -> Fallible<(Formula, bool)> {
    if latex.len() > MAXIMUM_BYTES {
        return Err(error(ErrorCode::TooLong, "The formula is too long."));
    }
    let (source, is_inline) = without_delimiters(latex);
    let expanded = macros::expand(source).map_err(|(code, message)| error(code, message))?;
    let expanded = builtin::expand(expanded.as_ref()).map_err(|(code, message)| error(code, message))?;
    let source: &str = &expanded;
    let mut reader = Reader::new(source);
    let mut list = reader.read_list(Until::End)?;
    if reader.at < source.len() {
        return Err(error(ErrorCode::MismatchedBraces, format!("Mismatched braces: {source}")));
    }
    if is_inline && !list.first.is_empty() {
        reader.prepend(&mut list, Atom::new(Kind::Style, Content::Style(LineStyle::Text)));
    }
    reader.check_capacity()?;
    reader.formula.root = list.first;
    Ok((reader.formula, reader.breaks_line))
}

fn without_delimiters(latex: &str) -> (&str, bool) {
    let is_space = |character: char| character.is_whitespace() || character == '\u{200B}';
    let start = latex.trim_start_matches(is_space);
    if !start.starts_with(['$', '\\']) {
        return (latex, false);
    }
    let trimmed = start.trim_end_matches(is_space);
    let opens = |open: &str| trimmed.starts_with(open) && cluster_end(trimmed, open.len() - 1) == open.len();
    let inside = |open: &str, close: &str| {
        let content = trimmed.strip_prefix(open)?.strip_suffix(close)?;
        let last = content.chars().next_back()?;
        (opens(open) && !joins_the_next(last)).then_some(content)
    };
    if let Some(content) = inside("\\[", "\\]").or_else(|| inside("$$", "$$")) {
        return (content, false);
    }
    match inside("\\(", "\\)").or_else(|| inside("$", "$").filter(|_| !opens("$$"))) {
        Some(content) => (content, true),
        None => (latex, false),
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Until {
    One,
    End,
    Brace,
    Bracket,
    InlineMath,
    Dollar,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Sign {
    Ascii(u8),
    Other,
}

#[derive(Clone, Copy)]
struct Draft {
    first: List,
    last: List,
}

impl Draft {
    const EMPTY: Self = Self { first: List::EMPTY, last: List::EMPTY };
}

#[derive(Clone, Copy)]
struct Environment<'a> {
    name: Option<&'a str>,
    has_ended: bool,
    drops_empty_row: bool,
    row_breaks: u32,
}

#[derive(Clone, Copy)]
enum Inner {
    Closed,
    Open(Option<Delimiter>),
}

struct Reader<'a> {
    source: &'a str,
    at: usize,
    depth: u32,
    font: FontStyle,
    scaled_size: u16,
    keeps_spaces: bool,
    breaks_line: bool,
    inner: Inner,
    inner_depth: u32,
    middles: usize,
    environment: Option<Environment<'a>>,
    formula: Formula,
}

impl<'a> Reader<'a> {
    fn new(source: &'a str) -> Self {
        let mut text = String::with_capacity(source.len() + source.len() / 2);
        text.push_str(source);
        Self {
            source,
            at: 0,
            depth: 0,
            font: FontStyle::Default,
            scaled_size: 0,
            keeps_spaces: false,
            breaks_line: false,
            inner: Inner::Closed,
            inner_depth: 0,
            middles: 0,
            environment: None,
            formula: Formula {
                text,
                atoms: Vec::with_capacity(source.len().min(1 << 17) / 2 + 1),
                tables: Vec::new(),
                cells: Vec::new(),
                root: List::EMPTY,
            },
        }
    }

    fn take(&mut self) -> Option<Sign> {
        let bytes = self.source.as_bytes();
        let byte = *bytes.get(self.at)?;
        let next = bytes.get(self.at + 1).copied().unwrap_or(0);
        if (byte | next) < 0x80 && !(byte == b'\r' && next == b'\n') {
            self.at += 1;
            return Some(Sign::Ascii(byte));
        }
        let end = cluster_end(self.source, self.at);
        let is_ascii = byte < 0x80 && end == self.at + 1;
        self.at = end;
        Some(if is_ascii { Sign::Ascii(byte) } else { Sign::Other })
    }

    fn next_is(&mut self, byte: u8) -> bool {
        let start = self.at;
        let is_same = self.take() == Some(Sign::Ascii(byte));
        self.at = start;
        is_same
    }

    fn takes(&mut self, byte: u8) -> bool {
        let start = self.at;
        let is_same = self.take() == Some(Sign::Ascii(byte));
        if !is_same {
            self.at = start;
        }
        is_same
    }

    fn skip_spaces(&mut self) {
        loop {
            let start = self.at;
            match self.take() {
                Some(Sign::Ascii(0x21..=0x7E)) => {
                    self.at = start;
                    return;
                }
                None => return,
                _ => {}
            }
        }
    }

    fn skip_whitespace(&mut self) {
        while self.source[self.at..].starts_with(char::is_whitespace) {
            self.take();
        }
    }

    fn expects(&mut self, byte: u8, message: &'static str) -> Fallible<()> {
        self.skip_spaces();
        if self.takes(byte) { Ok(()) } else { Err(error(ErrorCode::CharacterNotFound, message)) }
    }

    fn read_letters(&mut self) -> &'a str {
        let start = self.at;
        let bytes = self.source.as_bytes();
        while bytes.get(self.at).is_some_and(u8::is_ascii_alphabetic) {
            self.at += 1;
        }
        let is_joined = bytes.get(self.at).is_some_and(|byte| *byte >= 0x80);
        if self.at > start && is_joined && cluster_end(self.source, self.at - 1) != self.at {
            self.at -= 1;
        }
        &self.source[start..self.at]
    }

    fn read_command(&mut self) -> &'a str {
        let start = self.at;
        let name = self.read_letters();
        if name.is_empty() {
            match self.take() {
                Some(Sign::Ascii(byte)) if b"{}$#%&_| ,>:;!\\".contains(&byte) => {}
                Some(Sign::Ascii(byte)) if self.keeps_spaces && b"'`\".^~=(".contains(&byte) => {}
                Some(Sign::Other) if &self.source[start..self.at] == "\u{37E}" => {}
                _ => self.at = start,
            }
        } else if name == "operatorname" {
            self.takes(b'*');
        }
        &self.source[start..self.at]
    }

    fn read_environment(&mut self) -> Fallible<&'a str> {
        self.expects(b'{', "Missing {")?;
        self.skip_spaces();
        let start = self.at;
        self.read_letters();
        self.takes(b'*');
        let name = &self.source[start..self.at];
        self.expects(b'}', "Missing }")?;
        Ok(name)
    }

    fn read_color(&mut self) -> Fallible<()> {
        self.expects(b'{', "Missing {")?;
        self.skip_spaces();
        loop {
            let start = self.at;
            let is_named = match self.take() {
                Some(Sign::Ascii(byte)) => byte == b'#' || byte.is_ascii_alphanumeric(),
                Some(Sign::Other) => {
                    let cluster = &self.source[start..self.at];
                    [('A', 'Z'), ('a', 'z'), ('0', '9')].iter().any(|range| sorts_within(cluster, range.0, range.1))
                }
                None => break,
            };
            if !is_named {
                self.at = start;
                break;
            }
        }
        self.expects(b'}', "Missing }")
    }

    /// Skips the optional `[t]`, `[b]` or `[c]` that sets how an array sits on the line.
    fn skip_vertical_position(&mut self) {
        self.skip_whitespace();
        let Some(rest) = self.source[self.at..].strip_prefix('[') else { return };
        let rest = rest.trim_start_matches(' ');
        if !rest.starts_with(['t', 'b', 'c']) {
            return;
        }
        if let Some(rest) = rest[1..].trim_start_matches(' ').strip_prefix(']') {
            self.at = self.source.len() - rest.len();
        }
    }

    fn read_column_letter(&mut self) -> Option<Alignment> {
        let rest = self.source[self.at..].strip_prefix('[')?.trim_start_matches(' ');
        let alignment = match rest.as_bytes().first()? {
            b'l' => Alignment::Left,
            b'c' => Alignment::Center,
            b'r' => Alignment::Right,
            _ => return None,
        };
        let rest = rest[1..].trim_start_matches(' ').strip_prefix(']')?;
        self.at = self.source.len() - rest.len();
        Some(alignment)
    }

    fn skip_row_distance(&mut self) {
        let after = |rest: &'a str| {
            let rest = rest.strip_prefix('[')?.trim_start_matches(' ');
            let number = rest.strip_prefix(['-', '+']).unwrap_or(rest);
            let unit = number.trim_start_matches(|character: char| character.is_ascii_digit() || character == '.');
            let rest =
                unit.trim_start_matches(' ').trim_start_matches(|character: char| character.is_ascii_lowercase());
            let unit_length = unit.trim_start_matches(' ').len() - rest.len();
            let rest = rest.trim_start_matches(' ').strip_prefix(']')?;
            (unit.len() < number.len() && unit_length == 2).then_some(rest)
        };
        if let Some(rest) = after(&self.source[self.at..]) {
            self.at = self.source.len() - rest.len();
        }
    }

    fn read_length(&mut self) -> Option<i16> {
        self.read_mu().map(|length| length.round() as i16)
    }

    fn read_mu(&mut self) -> Option<f64> {
        let rest = self.source[self.at..].trim_start_matches(' ');
        let number = rest.trim_start_matches(['-', '+', ' ']);
        let is_negative = rest[..rest.len() - number.len()].matches('-').count() % 2 == 1;
        let unit = number.trim_start_matches(|character: char| character.is_ascii_digit() || character == '.');
        let value: f64 = number[..number.len() - unit.len()].parse().ok()?;
        let unit = unit.trim_start_matches(' ');
        let (_, scale) = UNITS.iter().find(|(name, _)| unit.starts_with(name))?;
        self.at = self.source.len() - unit.len() + 2;
        let length = (value * scale).min(LONGEST_SPACE);
        Some(if is_negative { -length } else { length })
    }

    fn read_space(&mut self, name: &str, in_braces: bool) -> Fallible<Atom> {
        let braced = if in_braces {
            self.takes(b'*');
            self.expects(b'{', "Missing {")?;
            true
        } else {
            self.skip_spaces();
            self.takes(b'{')
        };
        let length = self
            .read_length()
            .ok_or_else(|| error(ErrorCode::InvalidCommand, format!("Invalid length for \\{name}")))?;
        if braced {
            self.expects(b'}', "Missing }")?;
        }
        Ok(Atom::new(Kind::Space, Content::Space(length)))
    }

    fn read_rule(&mut self) -> Fallible<Atom> {
        let invalid = || error(ErrorCode::InvalidCommand, "Invalid length for \\rule");
        let sixteenths = |length: f64| (length * 16.0).round() as i16;
        self.skip_spaces();
        let mut raise = 0;
        if self.takes(b'[') {
            raise = self.read_mu().map(sixteenths).ok_or_else(invalid)?;
            self.skip_spaces();
            self.expects(b']', "Missing ]")?;
        }
        let mut sides = [0; 2];
        for side in &mut sides {
            self.skip_spaces();
            self.expects(b'{', "Missing {")?;
            *side = self.read_mu().map(sixteenths).ok_or_else(invalid)?;
            self.skip_spaces();
            self.expects(b'}', "Missing }")?;
        }
        let [width, height] = sides;
        Ok(Atom::new(Kind::Underline, Content::Rule { width, height, raise }))
    }

    fn read_label(&mut self) -> Fallible<()> {
        self.expects(b'{', "Missing {")?;
        while !self.takes(b'}') {
            self.take().ok_or_else(|| error(ErrorCode::MismatchedBraces, "Missing closing brace"))?;
        }
        Ok(())
    }

    fn read_tag(&mut self) -> Fallible<Draft> {
        let has_brackets = !self.takes(b'*');
        let mut list = self.single(Atom::new(Kind::Space, Content::Space(36)));
        let bracket = |reader: &mut Self, list: &mut Draft, sign: char| {
            if has_brackets {
                let sign = reader.sign(Kind::Ordinary, sign);
                reader.append(list, Atom { font: FontStyle::Roman, ..sign });
            }
        };
        bracket(self, &mut list, '(');
        let text = self.read_styled(Command::Font { style: FontStyle::Roman, keeps_spaces: true })?;
        self.link(&mut list, text);
        bracket(self, &mut list, ')');
        Ok(list)
    }

    fn takes_rules(&mut self) -> bool {
        let mut has_rule = false;
        loop {
            let start = self.at;
            self.skip_whitespace();
            if self.take() != Some(Sign::Ascii(b'\\')) || !matches!(self.read_command(), "hline" | "toprule" | "midrule" | "bottomrule") {
                self.at = start;
                return has_rule;
            }
            has_rule = true;
        }
    }

    fn read_delimiter(&mut self, command: &str, is_sized: bool) -> Fallible<Delimiter> {
        self.skip_spaces();
        let start = self.at;
        let name = match self.take() {
            None => return Err(error(ErrorCode::MissingDelimiter, format!("Missing delimiter for \\{command}"))),
            Some(Sign::Ascii(b'\\')) => match self.read_command() {
                "|" => "||",
                name => name,
            },
            _ => &self.source[start..self.at],
        };
        commands::delimiter(name).ok_or_else(|| {
            let slash = if is_sized { "\\" } else { "" };
            error(ErrorCode::InvalidDelimiter, format!("Invalid delimiter for {slash}{command}: {name}"))
        })
    }

    fn store(&mut self, atom: Atom) -> List {
        self.formula.atoms.push(Atom { scaled_size: self.scaled_size, ..atom });
        List::starting_at(self.formula.atoms.len() - 1)
    }

    fn atom(&mut self, list: List) -> Option<&mut Atom> {
        self.formula.atoms.get_mut(list.first()?)
    }

    fn link(&mut self, list: &mut Draft, more: Draft) {
        match self.atom(list.last) {
            Some(last) => last.rest = more.first,
            None => list.first = more.first,
        }
        if !more.last.is_empty() {
            list.last = more.last;
        }
    }

    fn append(&mut self, list: &mut Draft, atom: Atom) {
        let added = self.store(atom);
        self.link(list, Draft { first: added, last: added });
    }

    fn append_text(&mut self, list: &mut Draft, kind: Kind, text: Span) {
        self.append(list, Atom { font: self.font, ..Atom::new(kind, Content::Text(text)) });
    }

    fn append_structure(&mut self, list: &mut Draft, atom: Atom) {
        if let Content::Accent { list: inner, .. } = atom.content {
            self.set_default_font(inner);
        }
        self.append(list, Atom { font: self.font, ..atom });
    }

    fn prepend(&mut self, list: &mut Draft, atom: Atom) {
        let added = self.store(Atom { rest: list.first, ..atom });
        list.first = added;
        if list.last.is_empty() {
            list.last = added;
        }
    }

    fn single(&mut self, atom: Atom) -> Draft {
        let added = self.store(atom);
        Draft { first: added, last: added }
    }

    fn added_text(&mut self, text: &str) -> Span {
        let start = self.formula.text.len() as u32;
        self.formula.text.push_str(text);
        Span { start, end: self.formula.text.len() as u32 }
    }

    fn added_sign(&mut self, sign: char) -> Span {
        let start = self.formula.text.len() as u32;
        self.formula.text.push(sign);
        Span { start, end: self.formula.text.len() as u32 }
    }

    fn sign(&mut self, kind: Kind, sign: char) -> Atom {
        Atom::new(kind, Content::Text(self.added_sign(sign)))
    }

    fn read_smash(&mut self) -> Fallible<Atom> {
        let (mut has_ascent, mut has_descent) = (false, false);
        self.skip_whitespace();
        if self.takes(b'[') {
            (has_ascent, has_descent) = (true, true);
            while !self.takes(b']') {
                if self.takes(b't') {
                    has_ascent = false;
                } else if self.takes(b'b') {
                    has_descent = false;
                } else {
                    return Err(error(ErrorCode::InvalidCommand, "Invalid option for \\smash"));
                }
            }
        }
        let list = self.read()?;
        let content = Content::Resized { list, left_halves: 0, has_width: true, has_ascent, has_descent };
        Ok(Atom::new(Kind::Underline, content))
    }

    fn read_primes(&mut self) -> Fallible<List> {
        let mut list = Draft::EMPTY;
        let mut count = 1;
        while self.takes(b'\'') {
            count += 1;
        }
        while count > 0 {
            self.check_capacity()?;
            let (taken, sign) = match count {
                1 => (1, '\u{2032}'),
                2 => (2, '\u{2033}'),
                _ => (3, '\u{2034}'),
            };
            let text = self.added_sign(sign);
            self.append_text(&mut list, Kind::Ordinary, text);
            count -= taken;
        }
        self.skip_whitespace();
        if self.takes(b'^') {
            let more = self.read_list(Until::One)?;
            self.link(&mut list, more);
        }
        Ok(list.first)
    }

    fn read(&mut self) -> Fallible<List> {
        self.read_list(Until::One).map(|list| list.first)
    }

    fn read_optional_list(&mut self) -> Fallible<Option<List>> {
        self.skip_whitespace();
        if self.takes(b'[') { Ok(Some(self.read_list(Until::Bracket)?.first)) } else { Ok(None) }
    }

    fn read_list(&mut self, until: Until) -> Fallible<Draft> {
        if self.depth == MAXIMUM_DEPTH {
            let message = "Formula nesting exceeds maximum depth of 64.";
            return Err(error(ErrorCode::NestingTooDeep, message));
        }
        self.depth += 1;
        let previous = (self.font, self.scaled_size);
        let list = self.read_atoms(until)?;
        (self.font, self.scaled_size) = previous;
        self.depth -= 1;
        Ok(list)
    }

    fn check_capacity(&self) -> Fallible<()> {
        if self.formula.atoms.len() > MAXIMUM_ATOMS
            || self.formula.cells.len() > MAXIMUM_ATOMS
            || self.formula.text.len() > MAXIMUM_BYTES
        {
            return Err(error(ErrorCode::TooComplex, "Formula exceeds the storage limit."));
        }
        Ok(())
    }

    fn read_atoms(&mut self, until: Until) -> Fallible<Draft> {
        let mut list = Draft::EMPTY;
        let mut previous = List::EMPTY;
        loop {
            self.check_capacity()?;
            let start = self.at;
            let Some(sign) = self.take() else { break };
            match sign {
                Sign::Ascii(b'^' | b'_' | b'}' | b'&') if until == Until::One => {
                    self.at = start;
                    return Ok(list);
                }
                Sign::Ascii(b'}') if until == Until::Brace => return Ok(list),
                Sign::Ascii(b']') if until == Until::Bracket => return Ok(list),
                Sign::Ascii(mark @ (b'^' | b'_' | b'\''))
                    if mark != b'\'' || (!self.keeps_spaces && until != Until::One) =>
                {
                    let is_free = self.atom(previous).is_some_and(|atom| {
                        let script = if mark == b'_' { atom.subscript } else { atom.superscript };
                        script.is_none() && atom.kind.takes_scripts()
                    });
                    if !is_free {
                        self.append(&mut list, Atom::new(Kind::Ordinary, Content::Text(Span::EMPTY)));
                        previous = list.last;
                    }
                    let script = Some(if mark == b'\'' { self.read_primes()? } else { self.read()? });
                    if let Some(atom) = self.atom(previous) {
                        *(if mark == b'_' { &mut atom.subscript } else { &mut atom.superscript }) = script;
                    }
                    continue;
                }
                Sign::Ascii(b'{') => {
                    let group = self.read_list(Until::Brace)?;
                    self.link(&mut list, group);
                    if until == Until::One {
                        return Ok(list);
                    }
                    previous = group.last;
                    continue;
                }
                Sign::Ascii(b'}') => match &mut self.environment {
                    Some(environment) if environment.name.is_none() => {
                        environment.has_ended = true;
                        return Ok(list);
                    }
                    _ => return Err(error(ErrorCode::MismatchedBraces, "Mismatched braces.")),
                },
                Sign::Ascii(b'&') => {
                    if self.environment.is_some() {
                        return Ok(list);
                    }
                    let table = self.read_table(None, None, Some(list), false)?;
                    return Ok(self.single(table));
                }
                Sign::Ascii(b'\\') => {
                    if until == Until::InlineMath && self.takes(b')') {
                        return Ok(list);
                    }
                    let name = self.read_command();
                    let name = if name == "dots" && !self.keeps_spaces && self.centres_dots() { "cdots" } else { name };
                    let text_command = self.keeps_spaces.then(|| commands::text_command(name)).flatten();
                    if self.keeps_spaces && name.starts_with(|c: char| c.is_ascii_alphabetic()) {
                        self.skip_whitespace();
                    }
                    let command = text_command
                        .or_else(|| commands::command(name).copied())
                        .or_else(|| commands::math_text_sign(name))
                        .ok_or_else(|| error(ErrorCode::InvalidCommand, format!("Invalid command \\{name}")))?;
                    match command {
                        Command::Size(size) => {
                            self.scaled_size = size;
                            self.skip_whitespace();
                            continue;
                        }
                        Command::FontDeclaration(style) => {
                            self.font = style;
                            self.skip_whitespace();
                            continue;
                        }
                        Command::Sign(kind, sign) => {
                            let text = self.added_sign(sign);
                            self.append_text(&mut list, kind, text);
                        }
                        Command::Font { .. } | Command::Emphasis | Command::Colored | Command::Tag | Command::Described => {
                            if command == Command::Colored {
                                self.read_color()?;
                            }
                            let command = if command == Command::Described {
                                self.read_label()?;
                                Command::Font { style: self.font, keeps_spaces: self.keeps_spaces }
                            } else {
                                command
                            };
                            let group =
                                if command == Command::Tag { self.read_tag()? } else { self.read_styled(command)? };
                            self.link(&mut list, group);
                            if until == Until::One {
                                return Ok(list);
                            }
                            previous = group.last;
                            continue;
                        }
                        Command::Limits(limits) => {
                            self.set_limits(previous, limits)?;
                            continue;
                        }
                        Command::Label => {
                            self.read_label()?;
                            continue;
                        }
                        Command::NoNumber => continue,
                        Command::AllowBreak if !self.keeps_spaces => continue,
                        Command::Middle => {
                            if until != Until::End || self.depth != self.inner_depth {
                                return Err(error(ErrorCode::MissingLeft, "Missing matching \\left"));
                            }
                            let delimiter = self.read_delimiter("middle", false)?;
                            self.append(&mut list, Atom::new(Kind::Open, Content::Middle(delimiter)));
                            self.middles += 1;
                            previous = List::EMPTY;
                            continue;
                        }
                        Command::Right => {
                            if matches!(until, Until::Brace | Until::Bracket) || matches!(self.inner, Inner::Closed) {
                                return Err(error(ErrorCode::MissingLeft, "Missing matching \\left"));
                            }
                            self.inner = Inner::Open(Some(self.read_delimiter("right", false)?));
                            return Ok(list);
                        }
                        Command::Over { has_rule, brackets } => {
                            let rest = if until == Until::One { Until::End } else { until };
                            let denominator = self.read_list(rest)?.first;
                            let content = Content::Fraction {
                                numerator: list.first,
                                denominator,
                                has_rule,
                                brackets,
                                continued: None,
                            };
                            return Ok(self.single(Atom::new(Kind::Fraction, content)));
                        }
                        Command::End => {
                            self.end_environment()?;
                            return Ok(list);
                        }
                        Command::LineBreak | Command::CarriageReturn => {
                            if command == Command::LineBreak {
                                self.skip_row_distance();
                            }
                            if let Some(environment) = &mut self.environment {
                                environment.row_breaks += 1;
                                return Ok(list);
                            }
                            if command == Command::CarriageReturn {
                                let table = self.read_table(None, None, Some(list), true)?;
                                return Ok(self.single(table));
                            }
                            self.breaks_line = true;
                            self.append_text(&mut list, Kind::Relation, Span::EMPTY);
                        }
                        command => {
                            let atom = self.read_structure(command, name)?;
                            self.append_structure(&mut list, atom);
                        }
                    }
                }
                Sign::Ascii(b'$') if self.keeps_spaces && closes_math(&self.source[self.at..]) => {
                    let atom = self.read_inline_math(Until::Dollar)?;
                    self.append_structure(&mut list, atom);
                }
                Sign::Ascii(b'$') if !self.keeps_spaces && until == Until::Dollar => return Ok(list),
                Sign::Ascii(b'%') if !self.keeps_spaces && !self.source[..start].ends_with(|c: char| c.is_ascii_digit()) => {
                    self.at += self.source[self.at..].find(['\n', '\r']).unwrap_or(self.source.len() - self.at);
                    continue;
                }
                Sign::Ascii(byte) => match self.character(byte, start) {
                    Some((kind, text)) => self.append_text(&mut list, kind, text),
                    None => continue,
                },
                Sign::Other => match self.composed_character(start) {
                    Some(atom) => self.append_structure(&mut list, atom),
                    None => continue,
                },
            }
            previous = list.last;
            if until == Until::One {
                return Ok(list);
            }
        }
        match until {
            Until::Brace => Err(error(ErrorCode::MismatchedBraces, "Missing closing brace")),
            Until::Bracket => Err(error(ErrorCode::CharacterNotFound, "Expected character not found: ]")),
            Until::InlineMath => Err(error(ErrorCode::CharacterNotFound, "Missing \\)")),
            Until::Dollar => Err(error(ErrorCode::CharacterNotFound, "Missing $")),
            Until::One | Until::End => Ok(list),
        }
    }

    fn read_inline_math(&mut self, until: Until) -> Fallible<Atom> {
        let previous = (self.font, self.keeps_spaces);
        (self.font, self.keeps_spaces) = (FontStyle::Default, false);
        let mut list = self.read_list(until)?;
        (self.font, self.keeps_spaces) = previous;
        self.prepend(&mut list, Atom::new(Kind::Style, Content::Style(LineStyle::Text)));
        let [left, right] = [Delimiter::INVISIBLE; 2];
        Ok(Atom::new(Kind::Inner, Content::Inner { list: list.first, left, right, size: DelimiterSize::Fitting }))
    }

    fn centres_dots(&mut self) -> bool {
        let start = self.at;
        self.skip_whitespace();
        let at = self.at;
        let is_operator = |command| match command {
            Command::Class(kind) | Command::Sign(kind, _) => matches!(kind, Kind::BinaryOperator | Kind::Relation),
            Command::Not | Command::BinaryMod | Command::Arrow { .. } => true,
            Command::Operator { name, .. } => {
                matches!(name, "∑" | "∏" | "∐" | "⋀" | "⋁" | "⋂" | "⋃" | "⨀" | "⨁" | "⨂" | "⨆")
            }
            _ => false,
        };
        let centred = match self.take() {
            Some(Sign::Ascii(b'\\')) => commands::command(self.read_command()).copied().is_some_and(is_operator),
            Some(Sign::Ascii(b'+' | b'-' | b'*' | b'=' | b'<' | b'>' | b':')) => true,
            Some(Sign::Other) => {
                self.source[at..self.at].parse().ok().and_then(commands::pasted).is_some_and(is_operator)
            }
            _ => false,
        };
        self.at = start;
        centred
    }

    fn read_styled(&mut self, command: Command) -> Fallible<Draft> {
        self.skip_whitespace();
        let before = (self.font, self.keeps_spaces);
        match command {
            Command::Font { style, keeps_spaces } => (self.font, self.keeps_spaces) = (style, keeps_spaces),
            Command::Emphasis => {
                self.font = if self.font == FontStyle::Italic { FontStyle::Roman } else { FontStyle::Italic };
                self.keeps_spaces = true;
            }
            _ => {}
        }
        let group = self.read_list(Until::One)?;
        (self.font, self.keeps_spaces) = before;
        Ok(group)
    }

    fn set_limits(&mut self, previous: List, value: bool) -> Fallible<()> {
        if let Some(atom) = self.atom(previous)
            && let Content::Operator { limits, .. } | Content::Stack { limits, .. } = &mut atom.content
        {
            *limits = if value { Limits::AboveBelow } else { Limits::Side };
            return Ok(());
        }
        let message = if value {
            "Limits can only be applied to an operator."
        } else {
            "No limits can only be applied to an operator."
        };
        Err(error(ErrorCode::InvalidLimits, message))
    }

    fn set_default_font(&mut self, list: List) {
        let font = self.font;
        let mut rest = if font == FontStyle::Default { List::EMPTY } else { list };
        while let Some(atom) = self.atom(rest) {
            if atom.font == FontStyle::Default {
                atom.font = font;
            }
            rest = atom.rest;
        }
    }

    fn end_environment(&mut self) -> Fallible<()> {
        let Some(environment) = self.environment else {
            return Err(error(ErrorCode::MissingBegin, "Missing \\begin"));
        };
        let name = self.read_environment()?;
        if environment.name != Some(name) {
            let begun = environment.name.unwrap_or("(none)");
            let message = format!("Begin environment name {begun} does not match end name: {name}");
            return Err(error(ErrorCode::InvalidEnvironment, message));
        }
        self.environment = Some(Environment { has_ended: true, ..environment });
        Ok(())
    }

    fn character(&mut self, byte: u8, start: usize) -> Option<(Kind, Span)> {
        let kind = match byte {
            b'~' => return Some((Kind::Ordinary, self.added_sign(' '))),
            b'\t'..=b'\r' | b' ' if self.keeps_spaces => return Some((Kind::Ordinary, self.added_sign(' '))),
            b'0'..=b'9' => Kind::Number,
            b'a'..=b'z' | b'A'..=b'Z' => Kind::Variable,
            _ if self.keeps_spaces => Kind::Ordinary,
            b'\0'..=b' ' | 0x7F | b'$' | b'%' | b'#' => return None,
            b'(' | b'[' => Kind::Open,
            b')' | b']' | b'!' | b'?' => Kind::Close,
            b',' | b';' => Kind::Punctuation,
            b'=' | b'<' | b'>' => Kind::Relation,
            b':' => return Some((Kind::Relation, self.added_sign('\u{2236}'))),
            b'-' => return Some((Kind::BinaryOperator, self.added_sign('\u{2212}'))),
            b'\'' => return Some((Kind::Ordinary, self.added_sign('\u{2032}'))),
            b'+' => Kind::BinaryOperator,
            b'*' => return Some((Kind::BinaryOperator, self.added_sign('\u{2217}'))),
            b'.' => Kind::Number,
            _ => Kind::Ordinary,
        };
        Some((kind, Span { start: start as u32, end: self.at as u32 }))
    }

    fn composed_character(&mut self, start: usize) -> Option<Atom> {
        let cluster = &self.source[start..self.at];
        if self.keeps_spaces && cluster.starts_with(char::is_whitespace) {
            return Some(self.sign(Kind::Ordinary, ' '));
        }
        let marked = || (!self.keeps_spaces).then(|| marked_letter(cluster)).flatten();
        match accented_letter(cluster).or_else(marked) {
            Some((letter, None)) => Some(self.sign(Kind::Ordinary, letter)),
            Some((letter, Some(mark))) => {
                let atom = match letter {
                    'i' => self.sign(Kind::Ordinary, '\u{131}'),
                    'j' => self.sign(Kind::Ordinary, '\u{237}'),
                    letter => self.sign(Kind::Variable, letter),
                };
                let list = self.store(atom);
                Some(Atom::new(Kind::Accent, Content::Accent { mark, list }))
            }
            None => {
                let text = Content::Text(Span { start: start as u32, end: self.at as u32 });
                if !self.keeps_spaces
                    && cluster.parse::<char>().is_ok_and(|letter| matches!(letter, 'Α'..='Ρ' | 'Σ'..='Ω' | 'α'..='ω'))
                {
                    return Some(Atom::new(Kind::Variable, text));
                }
                let mut letters = cluster.chars();
                if let (false, Some(sign), None) = (self.keeps_spaces, letters.next(), letters.next()) {
                    match commands::pasted(sign) {
                        Some(Command::Sign(kind, sign)) => return Some(self.sign(kind, sign)),
                        Some(Command::Operator { name, limits }) => {
                            let name = self.added_text(name);
                            let limits = if limits { Limits::Display } else { Limits::Side };
                            return Some(Atom::new(Kind::LargeOperator, Content::Operator { name, limits }));
                        }
                        _ => {}
                    }
                }
                let is_drawn = self.keeps_spaces
                    || sorts_within(cluster, '\u{410}', '\u{44F}')
                    || cluster.parse::<char>().is_ok_and(is_visible);
                is_drawn.then(|| Atom::new(Kind::Ordinary, text))
            }
        }
    }

    fn fraction(&mut self, style: Option<LineStyle>, content: Content) -> Fallible<Atom> {
        let mut parts = [List::EMPTY; 2];
        for part in &mut parts {
            let mut list = self.read_list(Until::One)?;
            if let Some(style) = style {
                self.prepend(&mut list, Atom::new(Kind::Style, Content::Style(style)));
            }
            *part = list.first;
        }
        let [numerator, denominator] = parts;
        let content = match content {
            Content::Fraction { has_rule, brackets, continued, .. } => {
                Content::Fraction { numerator, denominator, has_rule, brackets, continued }
            }
            content => content,
        };
        Ok(Atom::new(Kind::Fraction, content))
    }

    fn stack(&mut self, mut base: Draft, spacing: i8) -> Atom {
        if spacing > 0 {
            if let Some(atom) = self.atom(base.first) {
                atom.kind = Kind::Ordinary;
            }
            self.prepend(&mut base, Atom::new(Kind::Space, Content::Space(spacing.into())));
        }
        Atom::new(Kind::LargeOperator, Content::Stack { base: base.first, spacing, limits: Limits::AboveBelow })
    }

    fn read_continued_alignment(&mut self) -> Fallible<Alignment> {
        self.skip_whitespace();
        if !self.next_is(b'[') {
            return Ok(Alignment::Center);
        }
        self.read_column_letter()
            .ok_or_else(|| error(ErrorCode::InvalidCommand, "Invalid continued fraction alignment"))
    }

    fn read_operator_name(&mut self, limits: bool) -> Fallible<Atom> {
        let mark = (self.formula.atoms.len(), self.formula.tables.len(), self.formula.cells.len());
        let before = self.formula.text.len();
        let list = self.read()?;
        let mut name = String::new();
        for atom in self.formula.atoms(list) {
            match atom.content {
                Content::Text(span) | Content::Operator { name: span, .. } => name.push_str(self.formula.text(span)),
                Content::Accent { mark, .. } => name.push(mark.character()),
                Content::Space(1..) => name.push(' '),
                _ => {}
            }
        }
        if name.is_empty() {
            return Err(error(ErrorCode::InvalidCommand, "Missing operator name for \\operatorname"));
        }
        self.formula.atoms.truncate(mark.0);
        self.formula.tables.truncate(mark.1);
        self.formula.cells.truncate(mark.2);
        self.formula.text.truncate(before);
        let name = self.added_text(&name);
        let limits = if limits { Limits::Display } else { Limits::Side };
        Ok(Atom::new(Kind::LargeOperator, Content::Operator { name, limits }))
    }

    fn read_inner(&mut self) -> Fallible<Atom> {
        let outer = (self.inner, self.inner_depth, self.middles);
        (self.inner, self.inner_depth, self.middles) = (Inner::Open(None), self.depth + 1, 0);
        let left = self.read_delimiter("left", false)?;
        let list = self.read_list(Until::End)?.first;
        let Inner::Open(Some(right)) = self.inner else {
            return Err(error(ErrorCode::MissingRight, "Missing \\right"));
        };
        let is_middle = |atom: &&Atom| matches!(atom.content, Content::Middle(_));
        if self.middles > 0 && self.formula.atoms(list).filter(is_middle).count() != self.middles {
            return Err(error(ErrorCode::MissingLeft, "Missing matching \\left"));
        }
        (self.inner, self.inner_depth, self.middles) = outer;
        Ok(Atom::new(Kind::Inner, Content::Inner { list, left, right, size: DelimiterSize::Fitting }))
    }

    fn read_structure(&mut self, command: Command, name: &'a str) -> Fallible<Atom> {
        const BAR: Delimiter = Delimiter::new('|');
        const OPEN_ANGLE: Delimiter = Delimiter::new('\u{2329}');
        const CLOSE_ANGLE: Delimiter = Delimiter::new('\u{232A}');
        let inner = |list, left, right| {
            Atom::new(Kind::Inner, Content::Inner { list, left, right, size: DelimiterSize::Fitting })
        };
        let plain = |has_rule, brackets, continued| Content::Fraction {
            numerator: List::EMPTY,
            denominator: List::EMPTY,
            has_rule,
            brackets,
            continued,
        };
        Ok(match command {
            Command::TextBox => {
                let list = self.read_styled(Command::Font { style: FontStyle::Roman, keeps_spaces: true })?.first;
                Atom::new(Kind::Underline, Content::Boxed(list))
            }
            Command::FramedColor => {
                self.read_color()?;
                self.read_color()?;
                let list = self.read_styled(Command::Font { style: FontStyle::Roman, keeps_spaces: true })?.first;
                Atom::new(Kind::Underline, Content::Boxed(list))
            }
            Command::Class(kind) => {
                let mut base = self.read_list(Until::One)?;
                if let Some(index) = base.first.first()
                    && let Some(atom) = self.formula.atoms.get(index)
                    && matches!(atom.kind, Kind::BinaryOperator | Kind::Relation)
                {
                    self.formula.make_ordinary(index);
                }
                let spacing = kind.operator_spacing();
                if spacing > 0 {
                    self.prepend(&mut base, Atom::new(Kind::Space, Content::Space(spacing.into())));
                }
                Atom::new(kind, Content::Stack { base: base.first, spacing, limits: Limits::Side })
            }
            Command::Strut => {
                let parenthesis = self.sign(Kind::Open, '(');
                let list = self.single(parenthesis).first;
                Atom::new(Kind::Underline, Content::Phantom { list, has_width: false, has_height: true })
            }
            Command::InlineMath => self.read_inline_math(Until::InlineMath)?,
            Command::Operator { name, limits } => {
                let name = self.added_text(name);
                let limits = if limits { Limits::Display } else { Limits::Side };
                Atom::new(Kind::LargeOperator, Content::Operator { name, limits })
            }
            Command::MathOperator => {
                let base = self.read()?;
                Atom::new(Kind::LargeOperator, Content::Stack { base, spacing: 0, limits: Limits::Side })
            }
            Command::ProbabilityLimit => {
                let name = self.added_text("plim");
                Atom::new(Kind::LargeOperator, Content::Operator { name, limits: Limits::AboveBelow })
            }
            Command::LimitWithLine { above } => {
                let text = self.added_text("lim");
                let letters = self.single(Atom::new(Kind::Ordinary, Content::Text(text)));
                let content = if above { Content::Overline(letters.first) } else { Content::Underline(letters.first) };
                let base = self.single(Atom::new(if above { Kind::Overline } else { Kind::Underline }, content));
                Atom::new(Kind::LargeOperator, Content::Stack { base: base.first, spacing: 0, limits: Limits::Display })
            }
            Command::Space(space) => Atom::new(Kind::Space, Content::Space(space.into())),
            Command::Length { in_braces } => self.read_space(name, in_braces)?,
            Command::Rule => self.read_rule()?,
            Command::Style(style) => Atom::new(Kind::Style, Content::Style(style)),
            Command::Accent(mark) => {
                let list = self.read()?;
                Atom::new(Kind::Accent, Content::Accent { mark, list })
            }
            Command::Fraction(style) => self.fraction(style, plain(true, Brackets::None, None))?,
            Command::ContinuedFraction => {
                let alignment = self.read_continued_alignment()?;
                self.fraction(None, plain(true, Brackets::None, Some(alignment)))?
            }
            Command::Binomial(style) => {
                let binomial = self.fraction(style, plain(false, Brackets::Round, None))?;
                let Some(style) = style else { return Ok(binomial) };
                let mut list = self.single(binomial);
                self.prepend(&mut list, Atom::new(Kind::Style, Content::Style(style)));
                inner(list.first, Delimiter::INVISIBLE, Delimiter::INVISIBLE)
            }
            Command::Bra => inner(self.read()?, OPEN_ANGLE, BAR),
            Command::Ket => inner(self.read()?, BAR, CLOSE_ANGLE),
            Command::BraKet => {
                let mut list = self.read_list(Until::One)?;
                let right = self.read_list(Until::One)?;
                let bar = self.sign(Kind::Ordinary, '|');
                self.append(&mut list, bar);
                self.link(&mut list, right);
                inner(list.first, OPEN_ANGLE, CLOSE_ANGLE)
            }
            Command::OperatorName { limits } => self.read_operator_name(limits)?,
            Command::Root => {
                let degree = self.read_optional_list()?;
                let radicand = self.read()?;
                Atom::new(Kind::Radical, Content::Radical { radicand, degree })
            }
            Command::Left => self.read_inner()?,
            Command::Sized { size, closes } => {
                let delimiter = self.read_delimiter(name, true)?;
                let (left, right) =
                    if closes { (Delimiter::INVISIBLE, delimiter) } else { (delimiter, Delimiter::INVISIBLE) };
                Atom::new(Kind::Inner, Content::Inner { list: List::EMPTY, left, right, size })
            }
            Command::Overline => Atom::new(Kind::Overline, Content::Overline(self.read()?)),
            Command::Underline => Atom::new(Kind::Underline, Content::Underline(self.read()?)),
            Command::Boxed => Atom::new(Kind::Underline, Content::Boxed(self.read()?)),
            Command::Brace { is_above } => {
                let list = self.read()?;
                let base = self.single(Atom::new(Kind::Underline, Content::Brace { list, is_above }));
                Atom { kind: Kind::Underline, ..self.stack(base, 0) }
            }
            Command::Phantom { has_width, has_height } => {
                Atom::new(Kind::Underline, Content::Phantom { list: self.read()?, has_width, has_height })
            }
            Command::Lap { left_halves, is_text } => {
                let list = if is_text {
                    self.read_styled(Command::Font { style: FontStyle::Roman, keeps_spaces: true })?.first
                } else {
                    self.read()?
                };
                let content = Content::Resized { list, left_halves, has_width: false, has_ascent: true, has_descent: true };
                Atom::new(Kind::Underline, content)
            }
            Command::Smash => self.read_smash()?,
            Command::Cross { rises, falls } => {
                Atom::new(Kind::Underline, Content::Crossed { list: self.read()?, rises, falls })
            }
            Command::SubStack => {
                self.expects(b'{', "Missing {")?;
                self.read_table(None, None, None, false)?
            }
            Command::PlainMatrix { is_parenthesized } => self.read_plain_matrix(is_parenthesized)?,
            Command::Begin => self.read_begin()?,
            Command::OverSet | Command::UnderSet => {
                let limit = Some(self.read()?);
                let base = self.read_list(Until::One)?;
                let spacing = match self.atom(base.first) {
                    Some(atom) if base.first == base.last && matches!(atom.content, Content::Text(_)) => {
                        atom.kind.operator_spacing()
                    }
                    _ => 0,
                };
                let stack = self.stack(base, spacing);
                if command == Command::OverSet {
                    Atom { superscript: limit, ..stack }
                } else {
                    Atom { subscript: limit, ..stack }
                }
            }
            Command::Arrow { character, minimum } => {
                let subscript = self.read_optional_list()?;
                let superscript = Some(self.read()?);
                Atom { subscript, superscript, ..Atom::new(Kind::Relation, Content::Arrow { character, minimum }) }
            }
            Command::BinaryMod => {
                let base = self.read_mod();
                self.stack(base, Kind::BinaryOperator.operator_spacing())
            }
            Command::ParenthesizedMod | Command::Parenthesized => {
                let mut list = Draft::EMPTY;
                if command == Command::ParenthesizedMod {
                    list = self.read_mod();
                    self.append(&mut list, Atom::new(Kind::Space, Content::Space(6)));
                }
                let argument = self.read_list(Until::One)?;
                self.link(&mut list, argument);
                Atom { is_modulus: true, ..inner(list.first, Delimiter::new('('), Delimiter::new(')')) }
            }
            Command::Not => self.read_not()?,
            _ => return Err(error(ErrorCode::InvalidCommand, format!("Invalid command \\{name}"))),
        })
    }

    fn read_not(&mut self) -> Fallible<Atom> {
        self.skip_whitespace();
        let argument = self.at;
        let is_braced = self.takes(b'{');
        if is_braced {
            self.skip_whitespace();
        }
        let start = self.at;
        let relation = match self.take() {
            Some(Sign::Ascii(b'\\')) => self.read_command(),
            _ => &self.source[start..self.at],
        };
        let negation = commands::negation(relation).filter(|_| {
            !is_braced || {
                self.skip_whitespace();
                self.takes(b'}')
            }
        });
        if let Some(negation) = negation {
            return match negation {
                Command::Sign(kind, sign) => Ok(self.sign(kind, sign)),
                negation => self.read_structure(negation, relation),
            };
        }
        self.at = argument;
        self.skip_narrow_spaces();
        let list = if self.source[self.at..].starts_with('}') { List::EMPTY } else { self.read()? };
        if !self.shows_something(list) {
            let message = format!("Unsupported \\not combination: {relation}");
            return Err(error(ErrorCode::InvalidCommand, message));
        }
        Ok(Atom::new(Kind::Underline, Content::Crossed { list, rises: true, falls: false }))
    }

    fn skip_narrow_spaces(&mut self) {
        loop {
            self.skip_whitespace();
            let start = self.at;
            let is_narrow = match self.take() {
                Some(Sign::Ascii(b'~')) => true,
                Some(Sign::Ascii(b'\\')) => {
                    matches!(commands::command(self.read_command()), Some(Command::Space(-5..=5)))
                }
                _ => false,
            };
            if !is_narrow {
                self.at = start;
                return;
            }
        }
    }

    fn shows_something(&self, list: List) -> bool {
        self.formula.atoms(list).any(|atom| match atom.content {
            Content::Space(_) | Content::Phantom { .. } | Content::Style(_) => false,
            Content::Text(span) => !self.formula.text(span).trim().is_empty(),
            _ => true,
        })
    }

    fn read_mod(&mut self) -> Draft {
        let name = self.added_text("mod");
        self.single(Atom::new(Kind::LargeOperator, Content::Operator { name, limits: Limits::Side }))
    }

    fn read_begin(&mut self) -> Fallible<Atom> {
        let name = self.read_environment()?;
        if matches!(name, "alignat" | "alignat*" | "alignedat" | "xalignat" | "xalignat*" | "xxalignat" | "xxalignat*") {
            return self.read_alignment_at(name);
        }
        if name == "subarray" {
            return self.read_subarray();
        }
        if name != "array" {
            let alignment = if name.ends_with("matrix*") {
                self.skip_whitespace();
                self.read_column_letter()
            } else {
                None
            };
            return self.read_table(Some(name), alignment, None, false);
        }
        self.skip_vertical_position();
        self.expects(b'{', "Missing {")?;
        let start = self.at;
        while self.at < self.source.len() && !self.next_is(b'}') {
            self.take();
        }
        let simple = &self.source[start..self.at];
        let is_simple = simple.bytes().all(|letter| b"lcr| ".contains(&letter));
        let listed = braced(&self.source[start - 1..])
            .filter(|&(list, after)| list.is_ascii() && after.bytes().next().is_none_or(|byte| byte < 0x80))
            .and_then(|(list, _)| Some((column_letters(list, 0)?, list.len())));
        let columns = match listed {
            Some((letters, length)) if !is_simple => {
                self.at = start + length + 1;
                self.added_text(&letters)
            }
            _ => {
                let columns = Span { start: start as u32, end: self.at as u32 };
                if !self.takes(b'}') || !is_simple {
                    let message = format!("Unsupported columns of an array: {simple}");
                    return Err(error(ErrorCode::InvalidEnvironment, message));
                }
                columns
            }
        };
        let table = self.read_table(Some(name), None, None, false)?;
        if let Content::Table(id) = table.content {
            self.formula.tables[id.0 as usize].alignments = Columns::Letters(columns);
        }
        Ok(table)
    }

    fn read_alignment_at(&mut self, name: &'a str) -> Fallible<Atom> {
        self.skip_whitespace();
        self.expects(b'{', "Missing {")?;
        self.skip_spaces();
        let start = self.at;
        while self.source[self.at..].starts_with(|character: char| character.is_ascii_digit()) {
            self.at += 1;
        }
        let pairs = self.source[start..self.at].parse::<u8>().ok().filter(|&pairs| pairs > 0);
        self.skip_spaces();
        self.expects(b'}', "Missing }")?;
        let table = self.read_table(Some(name), None, None, false)?;
        let columns = match table.content {
            Content::Table(id) => self.formula.tables[id.0 as usize].columns,
            _ => 0,
        };
        if pairs.is_none_or(|pairs| columns > 2 * u32::from(pairs)) {
            let message = format!("{name} environment has more columns than its count allows");
            return Err(error(ErrorCode::InvalidColumnCount, message));
        }
        Ok(table)
    }

    fn read_subarray(&mut self) -> Fallible<Atom> {
        self.skip_whitespace();
        self.expects(b'{', "Missing {")?;
        self.skip_spaces();
        let alignment = match self.take() {
            Some(Sign::Ascii(b'l')) => Some(Alignment::Left),
            Some(Sign::Ascii(b'c')) => Some(Alignment::Center),
            _ => None,
        };
        let Some(alignment) = alignment else {
            return Err(error(ErrorCode::InvalidEnvironment, "Unsupported columns of a subarray"));
        };
        self.skip_spaces();
        self.expects(b'}', "Missing }")?;
        self.read_table(Some("subarray"), Some(alignment), None, false)
    }

    fn read_plain_matrix(&mut self, is_parenthesized: bool) -> Fallible<Atom> {
        self.skip_whitespace();
        self.expects(b'{', "Missing {")?;
        let outer = self.environment;
        self.environment = Some(Environment { name: None, has_ended: false, row_breaks: 0, drops_empty_row: true });
        let table = self.read_cells(None, false)?;
        let has_ended = self.environment.is_some_and(|environment| environment.has_ended);
        self.environment = outer;
        if !has_ended {
            return Err(error(ErrorCode::MismatchedBraces, "Missing closing brace"));
        }
        let matrix = self.table(Table { cell_style: Some(LineStyle::Text), column_spacing: 18, ..table });
        if !is_parenthesized {
            return Ok(matrix);
        }
        let list = self.store(matrix);
        let (left, right) = (Delimiter::new('('), Delimiter::new(')'));
        Ok(Atom::new(Kind::Inner, Content::Inner { list, left, right, size: DelimiterSize::Fitting }))
    }

    fn read_cells(&mut self, mut first: Option<Draft>, separates_pairs: bool) -> Fallible<Table> {
        let mut table = Table {
            cell_style: None,
            columns: 0,
            rows: 0,
            column_spacing: 0,
            row_spacing: 0,
            ends_with_rule: false,
            alignments: Columns::Centered,
            first_cell: None,
        };
        let mut column = 0;
        let mut last: Option<usize> = None;
        loop {
            let has_ended = self.environment.is_none_or(|environment| environment.has_ended);
            if first.is_none() && (self.at == self.source.len() || has_ended) {
                break;
            }
            let has_rule_above = first.is_none()
                && column == 0
                && self.environment.is_some_and(|environment| environment.name.is_some())
                && self.takes_rules();
            let mut list = match first.take() {
                Some(list) => list,
                None => self.read_list(Until::End)?,
            };
            let has_ended = self.environment.is_none_or(|environment| environment.has_ended);
            if has_rule_above && has_ended && list.first.is_empty() {
                table.ends_with_rule = true;
                break;
            }
            let drops_empty_row = self.environment.is_some_and(|environment| environment.drops_empty_row);
            if drops_empty_row && has_ended && column == 0 && table.rows > 0 && list.first.is_empty() {
                break;
            }
            let row_breaks = self.environment.map_or(0, |environment| environment.row_breaks);
            if row_breaks > 1 {
                return Err(error(ErrorCode::InvalidTableState, "Invalid table row transition"));
            }
            table.columns = table.columns.max(column + 1);
            let rows = table.rows + 1 + row_breaks;
            if rows > MAXIMUM_CELLS || table.columns > MAXIMUM_CELLS / rows {
                return Err(error(ErrorCode::TableTooLarge, "Table exceeds supported dimensions"));
            }
            if separates_pairs && column % 2 == 1 {
                self.prepend(&mut list, Atom::new(Kind::Ordinary, Content::Text(Span::EMPTY)));
            }
            let index = self.formula.cells.len();
            self.formula.cells.push(Cell { list: list.first, ends_row: row_breaks == 1, has_rule_above, next: None });
            match last {
                Some(last) => self.formula.cells[last].next = NonZeroU32::new(index as u32),
                None => table.first_cell = Some(index as u32),
            }
            last = Some(index);
            column += 1;
            if row_breaks == 1 {
                table.rows += 1;
                column = 0;
                if let Some(environment) = &mut self.environment {
                    environment.row_breaks = 0;
                }
            }
        }
        if let Some(last) = last
            && column > 0
        {
            table.rows += 1;
            self.formula.cells[last].ends_row = true;
        }
        Ok(table)
    }

    fn read_table(
        &mut self,
        name: Option<&'a str>,
        alignment: Option<Alignment>,
        first: Option<Draft>,
        starts_new_row: bool,
    ) -> Fallible<Atom> {
        let outer = self.environment;
        self.environment = Some(Environment { name, has_ended: false, row_breaks: starts_new_row.into(), drops_empty_row: name.is_some() });
        let separates_pairs = matches!(name, Some("eqalign" | "split" | "aligned" | "align" | "align*" | "alignat" | "alignat*" | "alignedat" | "flalign" | "flalign*" | "xalignat" | "xalignat*" | "xxalignat" | "xxalignat*"));
        let table = self.read_cells(first, separates_pairs)?;
        let has_ended = self.environment.is_some_and(|environment| environment.has_ended);
        self.environment = outer;

        let Some(name) = name else {
            if !has_ended && first.is_none() {
                return Err(error(ErrorCode::MismatchedBraces, "Missing closing brace"));
            }
            return Ok(self.table(Table { row_spacing: 1, alignments: Columns::All(Alignment::Left), ..table }));
        };
        if !has_ended {
            return Err(error(ErrorCode::MissingEnd, "Missing \\end"));
        }
        let matrix = Table {
            cell_style: Some(LineStyle::Text),
            column_spacing: 18,
            alignments: alignment.map_or(Columns::Centered, Columns::All),
            ..table
        };
        const BAR: Delimiter = Delimiter::new('|');
        const DOUBLE_BAR: Delimiter = Delimiter::new('\u{2016}');
        let (left, right) = match name {
            "matrix" | "matrix*" | "array" => return Ok(self.table(matrix)),
            "smallmatrix" | "smallmatrix*" => {
                return Ok(self.table(Table { cell_style: Some(LineStyle::Script), column_spacing: 6, ..matrix }));
            }
            "psmallmatrix" | "bsmallmatrix" | "Bsmallmatrix" | "vsmallmatrix" | "Vsmallmatrix" => {
                let small = Table { cell_style: Some(LineStyle::Script), column_spacing: 6, ..matrix };
                let (left, right) = match name {
                    "psmallmatrix" => (Delimiter::new('('), Delimiter::new(')')),
                    "bsmallmatrix" => (Delimiter::new('['), Delimiter::new(']')),
                    "Bsmallmatrix" => (Delimiter::new('{'), Delimiter::new('}')),
                    "vsmallmatrix" => (BAR, BAR),
                    _ => (DOUBLE_BAR, DOUBLE_BAR),
                };
                let table = self.table(small);
                let list = self.store(table);
                return Ok(Atom::new(Kind::Inner, Content::Inner { list, left, right, size: DelimiterSize::Fitting }));
            }
            "subarray" => {
                if matrix.columns > 1 {
                    let message = "subarray environment can only have 1 column";
                    return Err(error(ErrorCode::InvalidColumnCount, message));
                }
                return Ok(self.table(Table { cell_style: Some(LineStyle::Script), column_spacing: 0, ..matrix }));
            }
            "pmatrix" | "pmatrix*" => (Delimiter::new('('), Delimiter::new(')')),
            "bmatrix" | "bmatrix*" => (Delimiter::new('['), Delimiter::new(']')),
            "Bmatrix" | "Bmatrix*" => (Delimiter::new('{'), Delimiter::new('}')),
            "vmatrix" | "vmatrix*" => (BAR, BAR),
            "Vmatrix" | "Vmatrix*" => (DOUBLE_BAR, DOUBLE_BAR),
            _ => return self.aligned_table(name, table),
        };
        let table = self.table(matrix);
        let list = self.store(table);
        Ok(Atom::new(Kind::Inner, Content::Inner { list, left, right, size: DelimiterSize::Fitting }))
    }

    fn aligned_table(&mut self, name: &str, table: Table) -> Fallible<Atom> {
        let limited = |is_allowed, columns: &str| {
            let message = || format!("{name} environment can {columns}");
            if is_allowed { Ok(()) } else { Err(error(ErrorCode::InvalidColumnCount, message())) }
        };
        let table = match name {
            "eqalign" | "split" | "aligned" | "align" | "align*" | "alignat" | "alignat*" | "alignedat" | "flalign" | "flalign*"
            | "xalignat" | "xalignat*" | "xxalignat" | "xxalignat*" => {
                limited(name != "split" || table.columns <= 2, "have at most 2 columns")?;
                Table { row_spacing: 1, alignments: Columns::Alternating, ..table }
            }
            "displaylines" | "gather" | "gather*" | "gathered" | "equation" | "equation*" | "multline" | "multline*" | "multlined"
            | "displaymath" | "math" | "subequations" => {
                limited(table.columns == 1, "only have 1 column")?;
                let cell_style = (name == "gathered").then_some(LineStyle::Display);
                Table { row_spacing: 1, cell_style, ..table }
            }
            "eqnarray" | "eqnarray*" => {
                limited(table.columns == 3, "only have 3 columns")?;
                Table { row_spacing: 1, column_spacing: 18, alignments: Columns::Equations, ..table }
            }
            "cases" | "dcases" | "rcases" | "drcases" => {
                limited(table.columns == 1 || table.columns == 2, "have 1 or 2 columns")?;
                let alignments = Columns::All(Alignment::Left);
                let style = if name.starts_with('d') { LineStyle::Display } else { LineStyle::Text };
                let row_spacing = i8::from(style == LineStyle::Display);
                let table = Table { column_spacing: 18, row_spacing, cell_style: Some(style), alignments, ..table };
                let mut sides = [Delimiter::new('{'), Delimiter::INVISIBLE];
                let table = self.table(table);
                let mut list = Draft::EMPTY;
                if name.ends_with("rcases") {
                    sides = [Delimiter::INVISIBLE, Delimiter::new('}')];
                } else {
                    self.append(&mut list, Atom::new(Kind::Space, Content::Space(3)));
                }
                let [left, right] = sides;
                self.append(&mut list, table);
                let content = Content::Inner { list: list.first, left, right, size: DelimiterSize::Fitting };
                return Ok(Atom::new(Kind::Inner, content));
            }
            _ => return Err(error(ErrorCode::InvalidEnvironment, format!("Unknown environment {name}"))),
        };
        Ok(self.table(table))
    }

    fn table(&mut self, table: Table) -> Atom {
        let id = TableId(self.formula.tables.len() as u32);
        self.formula.tables.push(table);
        Atom::new(Kind::Table, Content::Table(id))
    }
}

fn closes_math(rest: &str) -> bool {
    let mut depth = 0usize;
    let mut bytes = rest.bytes().enumerate();
    while let Some((at, byte)) = bytes.next() {
        match byte {
            b'\\' => {
                bytes.next();
            }
            b'{' => depth += 1,
            b'}' if depth == 0 => return false,
            b'}' => depth -= 1,
            b'$' if depth == 0 => return at > 0,
            _ => {}
        }
    }
    false
}

fn is_visible(character: char) -> bool {
    !(character.is_whitespace()
        || character.is_control()
        || matches!(
            character,
            '\u{AD}' | '\u{61C}' | '\u{180E}' | '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2060}'..='\u{206F}'
                | '\u{FE00}'..='\u{FE0F}' | '\u{FEFF}' | '\u{FFF9}'..='\u{FFFD}' | '\u{E0000}'..='\u{E0FFF}'
        ))
}

fn marked_letter(cluster: &str) -> Option<(char, Option<Mark>)> {
    let mut characters = cluster.chars();
    let (Some(letter), Some(accent), None) = (characters.next(), characters.next(), characters.next()) else {
        return None;
    };
    if !matches!(letter, 'a'..='z' | 'A'..='Z' | 'Α'..='Ρ' | 'Σ'..='Ω' | 'α'..='ω') {
        return None;
    }
    let mark = match accent {
        '\u{300}' => Mark::Grave,
        '\u{301}' => Mark::Acute,
        '\u{302}' => Mark::Hat,
        '\u{303}' => Mark::Tilde,
        '\u{304}' | '\u{305}' => Mark::Bar,
        '\u{306}' => Mark::Breve,
        '\u{307}' => Mark::Dot,
        '\u{308}' => Mark::DoubleDot,
        '\u{30A}' => Mark::Ring,
        '\u{30C}' => Mark::Check,
        '\u{20D7}' => Mark::Vector,
        '\u{20DB}' => Mark::TripleDot,
        _ => return None,
    };
    Some((letter, Some(mark)))
}

fn accented_letter(cluster: &str) -> Option<(char, Option<Mark>)> {
    const PLAIN: &str = "çøåæœßÇØÅÆŒ";
    const MARKED: [(Mark, &str, &str); 5] = [
        (Mark::Acute, "áéíóúýÁÉÍÓÚÝ", "aeiouyAEIOUY"),
        (Mark::Grave, "àèìòùÀÈÌÒÙ", "aeiouAEIOU"),
        (Mark::Hat, "âêîĵôûÂÊÎÔÛ", "aeijouAEIOU"),
        (Mark::DoubleDot, "äëïöüÿÄËÏÖÜ", "aeiouyAEIOU"),
        (Mark::Tilde, "ãñõÃÑÕ", "anoANO"),
    ];
    let mut characters = cluster.chars();
    let first = characters.next()?;
    let Some(accent) = characters.next() else {
        if first == '\u{212B}' {
            return Some(('\u{C5}', None));
        }
        if !('\u{C0}'..='\u{178}').contains(&first) {
            return None;
        }
        return PLAIN.contains(first).then_some((first, None)).or_else(|| {
            MARKED.iter().find_map(|(mark, composed, letters)| {
                let index = composed.chars().position(|character| character == first)?;
                Some((char::from(letters.as_bytes()[index]), Some(*mark)))
            })
        });
    };
    if characters.next().is_some() {
        return None;
    }
    let mark = match (first, accent) {
        ('a', '\u{30A}') => return Some(('\u{E5}', None)),
        ('A', '\u{30A}') => return Some(('\u{C5}', None)),
        ('c', '\u{327}') => return Some(('\u{E7}', None)),
        ('C', '\u{327}') => return Some(('\u{C7}', None)),
        (_, '\u{300}' | '\u{340}') => Mark::Grave,
        (_, '\u{301}' | '\u{341}') => Mark::Acute,
        (_, '\u{302}') => Mark::Hat,
        (_, '\u{303}') => Mark::Tilde,
        (_, '\u{308}') => Mark::DoubleDot,
        _ => return None,
    };
    let (_, _, letters) = MARKED.iter().find(|row| row.0 == mark)?;
    letters.contains(first).then_some((first, Some(mark)))
}

const MAX_COLUMN_LETTERS: usize = 256;
const MAX_COLUMN_DEPTH: usize = 8;

fn column_letters(spec: &str, depth: usize) -> Option<String> {
    if depth > MAX_COLUMN_DEPTH {
        return None;
    }
    let mut letters = String::new();
    let mut rest = spec;
    while let Some(first) = rest.chars().next() {
        rest = &rest[first.len_utf8()..];
        match first {
            'l' | 'c' | 'r' | '|' | ' ' => letters.push(first),
            ':' => letters.push('|'),
            '@' | '!' | '>' | '<' => rest = braced(rest)?.1,
            '*' => {
                let (count, after) = braced(rest)?;
                let (group, after) = braced(after)?;
                let count: usize = count.trim().parse().ok().filter(|&count| count <= 64)?;
                let group = column_letters(group, depth + 1)?;
                if letters.len().checked_add(group.len().checked_mul(count)?)? > MAX_COLUMN_LETTERS {
                    return None;
                }
                letters.push_str(&group.repeat(count));
                rest = after;
            }
            _ => return None,
        }
        if letters.len() > MAX_COLUMN_LETTERS {
            return None;
        }
    }
    Some(letters)
}

fn braced(text: &str) -> Option<(&str, &str)> {
    let text = text.trim_start().strip_prefix('{')?;
    let mut depth = 0;
    let mut characters = text.char_indices();
    while let Some((at, character)) = characters.next() {
        match character {
            '\\' => {
                characters.next();
            }
            '{' => depth += 1,
            '}' if depth == 0 => return Some((&text[..at], &text[at + 1..])),
            '}' => depth -= 1,
            _ => {}
        }
    }
    None
}
