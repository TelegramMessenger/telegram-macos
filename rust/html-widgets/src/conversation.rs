use crate::{Fallback, ascii};
use std::collections::HashMap;
#[derive(Debug)]
pub struct Participant<'a> {
    pub id: &'a str,
    pub me: bool,
}

#[derive(Debug)]
pub struct Message<'a> {
    pub sender: &'a str,
    pub html: String,
    pub delay: f64,
    pub keys: Vec<&'a str>,
}

#[derive(Debug, Default)]
pub struct Conversation<'a> {
    pub participants: Vec<Participant<'a>>,
    pub messages: Vec<Message<'a>>,
    pub actions: HashMap<&'a str, Vec<Message<'a>>>,
}

fn space(c: char) -> bool {
    matches!(c, ' ' | '\t' | '\u{200b}') || c.is_whitespace() && !newline(c)
}

fn newline(c: char) -> bool {
    matches!(c, '\n' | '\r' | '\x0b' | '\x0c' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

impl<'a> Conversation<'a> {
    pub fn parse(text: &'a str) -> Result<Self, Fallback> {
        let mut chat = Self::default();
        let mut action = None;
        let mut lines = text.split(newline).peekable();
        while let Some(line) = lines.next() {
            if let Some(name) = line.strip_prefix("@on ") {
                let name = ascii(name.trim_matches(space))?;
                chat.actions.insert(name, Vec::new());
                action = Some(name);
            } else if line == "---" || line.starts_with("--- ") {
                let mut tokens = ascii(&line[3..])?.split(space).filter(|s| !s.is_empty());
                let sender = tokens.next().unwrap_or_default();
                let (mut bare, mut delay, mut keys) = (false, 0., Vec::new());
                for token in tokens {
                    if token == "bare" {
                        bare = true
                    } else if let Some(s) = token.strip_prefix("delay=") {
                        if !s.bytes().all(|c| c.is_ascii_digit() || b"+-.eE".contains(&c)) {
                            return Err(Fallback::Delay);
                        }
                        delay = s.parse().unwrap_or(0.);
                    } else if let Some(s) = token.strip_prefix("on=") {
                        keys.extend(s.split(',').filter(|s| !s.is_empty()))
                    }
                }
                let mut body = Vec::new();
                while let Some(next) =
                    lines.next_if(|s| *s != "---" && !s.starts_with("--- ") && !s.starts_with("@on "))
                {
                    body.push(next)
                }
                let joined = body.join("\n");
                let content = joined.trim_matches(|c| space(c) || newline(c));
                let html = if bare { content.into() } else { format!("<div class=\"widget\">\n{content}\n</div>") };
                let message = Message { sender, html, delay, keys };
                if let Some(name) = action {
                    chat.actions.entry(name).or_default().push(message)
                } else {
                    chat.messages.push(message)
                }
            } else if let Some(("@participant", fields)) = line.split_once(space) {
                let mut fields = fields.split('|').map(|s| s.trim_matches(space));
                if let (Some(id), Some(_)) = (fields.next(), fields.next()) {
                    chat.participants.push(Participant { id: ascii(id)?, me: fields.nth(1) == Some("me") })
                }
            }
        }
        if !chat.participants.iter().any(|p| p.me) {
            chat.participants.insert(0, Participant { id: "me", me: true })
        }
        Ok(chat)
    }
}
