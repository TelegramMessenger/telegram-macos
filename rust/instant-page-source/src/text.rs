use super::*;
use telegram_characters::{canonical, is_same};

#[derive(Debug, Default, PartialEq)]
pub enum Text<'a> {
    #[default]
    Empty,
    Plain(&'a str),
    Parts(Vec<Text<'a>>),
    Styled(Style, Box<Text<'a>>),
    Link(Link<'a>, Box<Text<'a>>),
    Anchor(&'a str, Box<Text<'a>>),
    Button(Box<Text<'a>>),
    Emoji(i64, &'a str),
    Formula(&'a str),
    Image(&'a str),
}

impl Text<'_> {
    fn write_plain(&self, out: &mut String) {
        match self {
            Self::Empty | Self::Image(_) => (),
            Self::Plain(text) | Self::Emoji(_, text) | Self::Formula(text) => out.push_str(text),
            Self::Parts(parts) => parts.iter().for_each(|part| part.write_plain(out)),
            Self::Styled(_, inner) | Self::Link(_, inner) | Self::Anchor(_, inner) | Self::Button(inner) => {
                inner.write_plain(out);
            }
        }
    }

    pub fn plain(&self) -> String {
        let mut out = String::new();
        self.write_plain(&mut out);
        out
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Style {
    Bold,
    Italic,
    Underline,
    Strike,
    Fixed,
    Marked,
    Spoiler,
    Subscript,
    Superscript,
    Card,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Link<'a> {
    pub target: &'a str,
    pub webpage_id: &'a str,
    pub misnamed: bool,
    pub contact: bool,
    pub partial: bool,
}

#[derive(Clone, Copy, Default, PartialEq)]
struct Format {
    bold: bool,
    italic: bool,
    underline: bool,
    strike: bool,
    mono: bool,
    marked: bool,
    spoiler: bool,
    card: bool,
    script: i64,
    instant: bool,
    contact: bool,
}

#[derive(Clone, Copy, Default)]
struct Attributes<'a> {
    format: Format,
    link: Option<&'a str>,
    raised: Option<bool>,
}

impl<'a> Attributes<'a> {
    fn joins(self, other: Self) -> bool {
        self.format == other.format
            && match (self.link, other.link) {
                (Some(a), Some(b)) => is_same(a, b),
                (a, b) => a == b,
            }
    }

    fn fields(self, text: impl Into<Cow<'a, str>>) -> Fields<'a> {
        let mut run = Fields::default();
        run.insert("text", Value::String(text.into()));
        for (key, set) in [
            ("bold", self.format.bold),
            ("italic", self.format.italic),
            ("underline", self.format.underline),
            ("strike", self.format.strike),
            ("mono", self.format.mono),
            ("marked", self.format.marked),
            ("spoiler", self.format.spoiler),
            ("card", self.format.card),
            ("instant", self.format.instant),
            ("contact", self.format.contact),
        ] {
            if set {
                run.insert(key, Bool(true));
            }
        }
        if self.format.script != 0 {
            run.insert("script", Int(self.format.script));
        }
        if let Some(link) = self.link {
            run.insert("link", string(link));
        }
        run
    }
}

fn shifted(text: &str, raised: bool) -> Option<String> {
    text.chars()
        .map(|c| {
            let (digits, signs) = if raised {
                ("⁰¹²³⁴⁵⁶⁷⁸⁹", "⁺⁻⁻⁼⁽⁾ⁿⁱ")
            } else {
                ("₀₁₂₃₄₅₆₇₈₉", "₊₋₋₌₍₎")
            };
            match c.to_digit(10) {
                Some(digit) => digits.chars().nth(digit as usize),
                None => "+-−=()ni".chars().zip(signs.chars()).find(|pair| pair.0 == c).map(|pair| pair.1),
            }
        })
        .collect()
}

fn shifts(text: &Text<'_>, raised: bool, depth: usize) -> bool {
    check_depth(depth).is_ok()
        && match text {
            Text::Empty => true,
            Text::Plain(text) => shifted(text, raised).is_some(),
            Text::Parts(parts) => parts.iter().all(|part| shifts(part, raised, depth + 1)),
            Text::Styled(Style::Subscript | Style::Superscript, _) => false,
            Text::Styled(_, inner) | Text::Link(_, inner) | Text::Anchor(_, inner) | Text::Button(inner) => {
                shifts(inner, raised, depth + 1)
            }
            Text::Emoji(..) | Text::Formula(_) | Text::Image(_) => false,
        }
}

#[derive(Default)]
pub struct Runs<'a> {
    pub values: Vec<Value<'a>>,
    pub links: BTreeMap<Cow<'a, str>, (&'a str, &'a str)>,
    pub misnamed: BTreeMap<Cow<'a, str>, &'a str>,
    pub anchors: Vec<(&'a str, bool)>,
    pub partial: bool,
    last: Option<Attributes<'a>>,
}

impl<'a> Runs<'a> {
    fn append(&mut self, text: impl Into<Cow<'a, str>>, style: Attributes<'a>) {
        let text = text.into();
        if text.is_empty() {
            return;
        }
        if let Some(old) = self.last
            && old.joins(style)
            && let Some(Record(run)) = self.values.last_mut()
            && let Some(Value::String(previous)) = run.place("text")
        {
            previous.to_mut().push_str(&text);
            if style.link != old.link
                && let Some(link) = style.link
                && let Some(old) = run.place("link")
            {
                *old = string(link);
            }
        } else {
            self.values.push(Record(style.fields(text)));
        }
        self.last = Some(style);
    }

    fn walk(&mut self, text: &Text<'a>, mut style: Attributes<'a>, depth: usize) -> Result<(), TooDeep> {
        check_depth(depth)?;
        match text {
            Text::Empty => (),
            Text::Plain(text) => match style.raised.and_then(|raised| shifted(text, raised)) {
                Some(shifted) => self.append(shifted, style),
                None => self.append(*text, style),
            },
            Text::Parts(parts) => {
                for part in parts {
                    self.walk(part, style, depth + 1)?;
                }
            }
            Text::Styled(kind, inner) => {
                match kind {
                    Style::Bold => style.format.bold = true,
                    Style::Italic => style.format.italic = true,
                    Style::Underline => style.format.underline = true,
                    Style::Strike => style.format.strike = true,
                    Style::Fixed => style.format.mono = true,
                    Style::Marked => style.format.marked = true,
                    Style::Spoiler => style.format.spoiler = true,
                    Style::Card => style.format.card = true,
                    Style::Subscript | Style::Superscript => {
                        let raised = *kind == Style::Superscript;
                        if style.format.script == 0 && shifts(inner, raised, depth + 1) {
                            style.raised = Some(raised);
                        } else {
                            style.format.script += 1;
                        }
                    }
                }
                self.walk(inner, style, depth + 1)?;
            }
            Text::Link(link, inner) => {
                if !link.webpage_id.is_empty() {
                    style.format.instant = true;
                    self.links.entry(canonical(link.target)).or_insert((link.target, "")).1 = link.webpage_id;
                }
                if link.misnamed {
                    self.misnamed.entry(canonical(link.target)).or_insert(link.target);
                }
                self.partial |= link.partial;
                style.format.contact |= link.contact;
                style.link = Some(link.target);
                self.walk(inner, style, depth + 1)?;
            }
            Text::Anchor(name, inner) => {
                self.anchors.push((name, matches!(**inner, Text::Empty)));
                self.walk(inner, style, depth + 1)?;
            }
            Text::Button(inner) => {
                self.partial = true;
                self.walk(inner, style, depth + 1)?;
            }
            Text::Emoji(file, alt) => {
                self.last = None;
                let mut run = style.fields(if alt.is_empty() { " " } else { alt });
                run.insert("emoji", string(file.to_string()));
                self.values.push(Record(run));
            }
            Text::Formula(latex) | Text::Image(latex) => {
                self.partial = true;
                self.append(*latex, style);
            }
        }
        Ok(())
    }
}

pub fn runs<'a>(text: &Text<'a>) -> Result<Runs<'a>, TooDeep> {
    let mut result = Runs::default();
    result.walk(text, Attributes::default(), 0)?;
    Ok(result)
}
