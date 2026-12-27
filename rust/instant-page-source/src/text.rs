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

#[derive(Default)]
pub struct Runs<'a> {
    pub values: Vec<Value>,
    pub links: BTreeMap<String, (&'a str, &'a str)>,
    pub misnamed: BTreeMap<String, &'a str>,
    pub anchors: Vec<(&'a str, bool)>,
    pub partial: bool,
}

impl<'a> Runs<'a> {
    fn append(&mut self, text: &str, style: &Fields) {
        if text.is_empty() {
            return;
        }
        if let Some(Record(last)) = self.values.last_mut()
            && last.len() == style.len() + 1
            && !last.contains_key("emoji")
            && style.iter().all(|(key, value)| match (last.get(key), value) {
                (Some(Value::String(a)), Value::String(b)) => is_same(a, b),
                (old, value) => old == Some(value),
            })
            && let Some(Value::String(previous)) = last.get_mut("text")
        {
            previous.push_str(text);
            if let Some(link) = style.get("link") {
                last.insert("link", link.clone());
            }
            return;
        }
        let mut run = style.clone();
        run.insert("text", string(text));
        self.values.push(Record(run));
    }

    fn walk(&mut self, parts: &[Part<'a>], style: &Fields, depth: usize) -> Result<(), Refusal> {
        check_depth(depth)?;
        for part in parts {
            match part {
                Part::Text(text) => self.append(text, style),
                Part::Styled(kind, children) => {
                    let mut next = style.clone();
                    let key = match kind {
                        Style::Bold => "bold",
                        Style::Italic => "italic",
                        Style::Underline => "underline",
                        Style::Strike => "strike",
                        Style::Fixed => "mono",
                        Style::Marked => "marked",
                        Style::Spoiler => "spoiler",
                        Style::Card => "card",
                        Style::Script => "script",
                    };
                    let value = match kind {
                        Style::Script => Int(if let Some(Int(n)) = style.get(key) { n + 1 } else { 1 }),
                        _ => Bool(true),
                    };
                    next.insert(key, value);
                    self.walk(children, &next, depth + 1)?;
                }
                Part::Link(link, children) => {
                    let mut next = style.clone();
                    let target = match link {
                        Link::Url { target, webpage, site, labels } => {
                            if let Some(page) = webpage {
                                next.insert("instant", Bool(true));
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
                            next.insert("contact", Bool(true));
                            target
                        }
                        Link::Ton(target) => {
                            self.partial = true;
                            target
                        }
                        Link::Target(target) => target,
                    };
                    next.insert("link", string(target));
                    self.walk(children, &next, depth + 1)?;
                }
                Part::Anchor { name, empty, parts } => {
                    self.anchors.push((name, *empty));
                    self.walk(parts, style, depth + 1)?;
                }
                Part::Button(children) => {
                    self.partial = true;
                    self.walk(children, style, depth + 1)?;
                }
                Part::Emoji(file, alt) => {
                    let mut run = style.clone();
                    run.insert("text", string(if alt.is_empty() { " " } else { alt }));
                    run.insert("emoji", string(file));
                    self.values.push(Record(run));
                }
                Part::Formula(latex) => {
                    self.partial = true;
                    self.append(latex, style);
                }
                Part::Image(latex) => {
                    self.partial = true;
                    self.append(latex.unwrap_or(""), style);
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
        Text::Plain(s) => result.append(s, &Fields::new()),
        Text::Rich { parts, .. } => result.walk(parts, &Fields::new(), 0)?,
    }
    Ok(result)
}
