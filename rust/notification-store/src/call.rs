use std::collections::BTreeMap;

#[derive(Default, Debug, Clone, Copy)]
pub struct Capabilities {
    pub actions: bool,
    pub body: bool,
    pub body_markup: bool,
    pub inhibitions: bool,
    pub inline_reply: bool,
    pub sound: bool,
}

impl Capabilities {
    pub fn from_names(names: &[&str]) -> Self {
        Self {
            actions: names.contains(&"actions"),
            body: names.contains(&"body"),
            body_markup: names.contains(&"body-markup"),
            inhibitions: names.contains(&"inhibitions"),
            inline_reply: names.contains(&"inline-reply"),
            sound: names.contains(&"sound"),
        }
    }
}

#[derive(Clone, Copy)]
pub struct Reply<'a> {
    pub title: &'a str,
    pub placeholder: &'a str,
    pub submit: &'a str,
}

#[derive(Clone, Copy, Default)]
pub struct Request<'a> {
    pub title: &'a str,
    pub subtitle: Option<&'a str>,
    pub body: &'a str,
    pub sound: Option<&'a str>,
    pub dismiss: Option<&'a str>,
    pub reply: Option<Reply<'a>>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Open,
    Dismiss,
    Reply,
}

impl Action {
    pub fn named(name: &str) -> Option<Self> {
        [Self::Open, Self::Dismiss, Self::Reply].into_iter().find(|action| action.name() == name)
    }

    pub fn name(self) -> &'static str {
        match self {
            Self::Open => "default",
            Self::Dismiss => "dismiss",
            Self::Reply => "inline-reply",
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Hint {
    Text(String),
    Flag(bool),
}

#[derive(Debug, PartialEq, Eq)]
pub struct Call {
    pub summary: String,
    pub body: String,
    pub actions: Vec<(Action, String)>,
    pub hints: BTreeMap<&'static str, Hint>,
}

fn bus_text(s: &str) -> String {
    s.replace('\0', "�")
}

fn body(request: Request<'_>, caps: Capabilities) -> String {
    if !caps.body {
        return String::new();
    }
    let subtitle = request.subtitle.unwrap_or_default();
    let mut result = String::with_capacity(subtitle.len() + request.body.len());
    for part in [subtitle, request.body].into_iter().filter(|s| !s.is_empty()) {
        if !result.is_empty() {
            result.push('\n');
        }
        for c in part.chars() {
            match c {
                '\0' => result.push('�'),
                '&' if caps.body_markup => result.push_str("&amp;"),
                '<' if caps.body_markup => result.push_str("&lt;"),
                '>' if caps.body_markup => result.push_str("&gt;"),
                _ => result.push(c),
            }
        }
    }
    result
}

fn is_file(sound: &str) -> bool {
    let bytes = sound.as_bytes();
    !bytes.contains(&0) && (matches!(bytes.first(), Some(b'/' | b'\\')) || bytes.get(1) == Some(&b':'))
}

impl Call {
    pub fn new(request: Request<'_>, caps: Capabilities) -> Self {
        let mut actions = Vec::new();
        let mut hints = BTreeMap::from([("category", Hint::Text("im.received".into()))]);
        if caps.actions {
            actions.push((Action::Open, String::new()));
            if let Some(title) = request.dismiss {
                actions.push((Action::Dismiss, bus_text(title)));
            }
            if let Some(reply) = request.reply.filter(|_| caps.inline_reply) {
                actions.push((Action::Reply, bus_text(reply.title)));
                hints.insert("x-kde-reply-placeholder-text", Hint::Text(bus_text(reply.placeholder)));
                hints.insert("x-kde-reply-submit-button-text", Hint::Text(bus_text(reply.submit)));
            }
        }
        if caps.sound {
            let (name, value) = match request.sound {
                Some(file) if is_file(file) => ("sound-file", Hint::Text(file.into())),
                Some(_) => ("sound-name", Hint::Text("message-new-instant".into())),
                None => ("suppress-sound", Hint::Flag(true)),
            };
            hints.insert(name, value);
        }
        Self { summary: bus_text(request.title), body: body(request, caps), actions, hints }
    }
}
