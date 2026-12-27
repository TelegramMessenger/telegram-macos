use super::*;
use telegram_characters::{canonical, is_same};

#[derive(Default)]
pub enum Text<'a> {
    #[default]
    Empty,
    Plain(&'a str),
    Rich {
        plain: &'a str,
        parts: Vec<Part<'a>>,
    },
}

impl<'a> Text<'a> {
    pub fn plain(&self) -> &'a str {
        match self {
            Self::Empty => "",
            Self::Plain(text) | Self::Rich { plain: text, .. } => text,
        }
    }
}

#[derive(Clone, Copy)]
pub enum Style {
    Bold,
    Italic,
    Underline,
    Strike,
    Fixed,
    Marked,
    Spoiler,
    Script,
    Card,
}

pub enum Link<'a> {
    Url { target: &'a str, webpage: Option<&'a str>, site: Option<&'a str>, labels: &'a [Option<&'a str>] },
    Contact(&'a str),
    Target(&'a str),
    Ton(&'a str),
}

pub enum Part<'a> {
    Text(&'a str),
    Styled(Style, Vec<Part<'a>>),
    Link(Link<'a>, Vec<Part<'a>>),
    Anchor { name: &'a str, empty: bool, parts: Vec<Part<'a>> },
    Button(Vec<Part<'a>>),
    Emoji(i64, &'a str),
    Formula(&'a str),
    Image(Option<&'a str>),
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
}

impl Attributes<'_> {
    fn joins(self, other: Self) -> bool {
        self.format == other.format
            && match (self.link, other.link) {
                (Some(a), Some(b)) => is_same(a, b),
                (a, b) => a == b,
            }
    }

    fn fields(self, text: &str) -> Fields {
        let mut run = Fields::new();
        run.insert("text", string(text));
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

#[derive(Default)]
pub struct Runs<'a> {
    pub values: Vec<Value>,
    pub links: BTreeMap<String, (&'a str, &'a str)>,
    pub misnamed: BTreeMap<String, &'a str>,
    pub anchors: Vec<(&'a str, bool)>,
    pub partial: bool,
}

impl<'a> Runs<'a> {
    fn append(&mut self, text: &str, style: Attributes<'a>, last: &mut Option<Attributes<'a>>) {
        if text.is_empty() {
            return;
        }
        if let Some(old) = last
            && old.joins(style)
            && let Some(Record(run)) = self.values.last_mut()
            && let Some(Value::String(previous)) = run.get_mut("text")
        {
            previous.push_str(text);
            if style.link != old.link
                && let Some(link) = style.link
            {
                run.insert("link", string(link));
            }
        } else {
            self.values.push(Record(style.fields(text)));
        }
        *last = Some(style);
    }

    fn walk(
        &mut self,
        parts: &[Part<'a>],
        style: Attributes<'a>,
        last: &mut Option<Attributes<'a>>,
        depth: usize,
    ) -> Result<(), Refusal> {
        check_depth(depth)?;
        for part in parts {
            match part {
                Part::Text(text) => self.append(text, style, last),
                Part::Styled(kind, children) => {
                    let mut next = style;
                    match kind {
                        Style::Bold => next.format.bold = true,
                        Style::Italic => next.format.italic = true,
                        Style::Underline => next.format.underline = true,
                        Style::Strike => next.format.strike = true,
                        Style::Fixed => next.format.mono = true,
                        Style::Marked => next.format.marked = true,
                        Style::Spoiler => next.format.spoiler = true,
                        Style::Card => next.format.card = true,
                        Style::Script => next.format.script += 1,
                    }
                    self.walk(children, next, last, depth + 1)?;
                }
                Part::Link(link, children) => {
                    let mut next = style;
                    let target = match link {
                        Link::Url { target, webpage, site, labels } => {
                            if let Some(page) = webpage {
                                next.format.instant = true;
                                self.links.entry(canonical(target).into_owned()).or_insert((target, page)).1 = page;
                            }
                            if labels.iter().any(|label| match (label, site) {
                                (Some(a), Some(b)) => !is_same(a, b),
                                (a, b) => a != b,
                            }) {
                                self.misnamed.entry(canonical(target).into_owned()).or_insert(target);
                            }
                            target
                        }
                        Link::Contact(target) => {
                            next.format.contact = true;
                            target
                        }
                        Link::Ton(target) => {
                            self.partial = true;
                            target
                        }
                        Link::Target(target) => target,
                    };
                    next.link = Some(target);
                    self.walk(children, next, last, depth + 1)?;
                }
                Part::Anchor { name, empty, parts } => {
                    self.anchors.push((name, *empty));
                    self.walk(parts, style, last, depth + 1)?;
                }
                Part::Button(children) => {
                    self.partial = true;
                    self.walk(children, style, last, depth + 1)?;
                }
                Part::Emoji(file, alt) => {
                    *last = None;
                    let mut run = style.fields(if alt.is_empty() { " " } else { alt });
                    run.insert("emoji", string(file));
                    self.values.push(Record(run));
                }
                Part::Formula(latex) => {
                    self.partial = true;
                    self.append(latex, style, last);
                }
                Part::Image(latex) => {
                    self.partial = true;
                    self.append(latex.unwrap_or(""), style, last);
                }
            }
        }
        Ok(())
    }
}

pub fn runs<'a>(text: &Text<'a>) -> Result<Runs<'a>, Refusal> {
    let mut result = Runs::default();
    match text {
        Text::Empty => (),
        Text::Plain(s) => result.append(s, Attributes::default(), &mut None),
        Text::Rich { parts, .. } => result.walk(parts, Attributes::default(), &mut None, 0)?,
    }
    Ok(result)
}
