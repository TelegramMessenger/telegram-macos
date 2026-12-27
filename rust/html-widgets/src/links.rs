use crate::{Fallback, ascii};
use std::collections::BTreeMap;

pub fn content(url: &str) -> Result<Option<&str>, Fallback> {
    let s = ascii(url)?.trim_matches(|c: char| c.is_ascii_control() || c == ' ');
    Ok(s.split_once(':')
        .filter(|(scheme, _)| scheme.eq_ignore_ascii_case("https") && !s.bytes().any(|b| b.is_ascii_control()))
        .map(|_| s))
}

fn decode(text: &str) -> Result<String, Fallback> {
    let mut result = Vec::with_capacity(text.len());
    let mut bytes = text.bytes();
    while let Some(c) = bytes.next() {
        if c == b'%' {
            let mut digit = || bytes.next().and_then(|b| char::from(b).to_digit(16)).ok_or(Fallback::UrlComponents);
            result.push((digit()? * 16 + digit()?) as u8)
        } else {
            result.push(c)
        }
    }
    let value = String::from_utf8(result).map_err(|_| Fallback::UrlComponents)?;
    ascii(&value)?;
    Ok(value)
}

fn parts(text: &str) -> Result<(&str, &str), Fallback> {
    if !ascii(text)?.bytes().all(|b| b.is_ascii_alphanumeric() || b"-_.~:/?&=+%#".contains(&b)) {
        return Err(Fallback::UrlComponents);
    }
    let rest = text.split('#').next().unwrap_or_default();
    Ok(rest.split_once('?').unwrap_or((rest, "")))
}

fn items(query: &str) -> impl Iterator<Item = Result<(String, Option<String>), Fallback>> {
    query.split('&').filter(move |_| !query.is_empty()).map(|item| {
        if item.is_empty() {
            return Err(Fallback::UrlComponents);
        }
        let (name, value) = item.split_once('=').map_or((item, None), |(n, v)| (n, Some(v)));
        Ok((decode(name)?, value.map(decode).transpose()?))
    })
}

#[derive(Debug, PartialEq)]
pub struct Chat {
    pub command: String,
    pub params: BTreeMap<String, String>,
}

pub fn chat(text: &str) -> Result<Option<Chat>, Fallback> {
    let Some(rest) = text.strip_prefix("chat:") else { return Ok(None) };
    let (path, query) = parts(rest)?;
    let command = decode(path)?.rsplit('/').find(|s| !s.is_empty()).unwrap_or("/").to_owned();
    let mut params = BTreeMap::new();
    for pair in items(query) {
        let (k, v) = pair?;
        params.insert(k, v.unwrap_or_default());
    }
    Ok(Some(Chat { command, params }))
}

#[derive(Debug, PartialEq)]
pub struct Game {
    pub game: String,
    pub key: String,
    pub watching: bool,
}

impl Game {
    pub fn parse(text: &str, host: &str, force_watch: bool) -> Result<Option<Self>, Fallback> {
        let Some(rest) = ascii(text)?.trim().strip_prefix("https://") else { return Ok(None) };
        let (path, query) = parts(rest)?;
        let Some((server, path)) = path.split_once('/') else { return Ok(None) };
        if server.contains(['%', ':']) || !server.is_ascii() || server.is_empty() {
            return Err(Fallback::UrlComponents);
        }
        if server != ascii(host)? {
            return Ok(None);
        }
        let mut pieces = path.split('/').filter(|p| !p.is_empty());
        let (Some(kind), Some(game), None) = (pieces.next(), pieces.next(), pieces.next()) else { return Ok(None) };
        let kind = decode(kind)?;
        let game = decode(game)?;
        if !matches!(kind.as_str(), "play" | "watch") || !game.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-') {
            return Ok(None);
        }
        for pair in items(query) {
            let (name, value) = pair?;
            if name != "key" {
                continue;
            }
            let Some(key) = value else { return Ok(None) };
            if key.bytes().any(|b| b.is_ascii_control()) {
                return Err(Fallback::UrlComponents);
            }
            return Ok((24..=100).contains(&key.len()).then_some(Self {
                game,
                key,
                watching: kind == "watch" || force_watch,
            }));
        }
        Ok(None)
    }

    pub fn path(&self) -> String {
        use std::fmt::Write;
        if !self.watching {
            return format!("api/games/{}/join", self.game);
        }
        let mut out = format!("api/games/{}/view?key=", self.game);
        for b in self.key.bytes() {
            if b.is_ascii_alphanumeric() || b"-._~!$'()*+,;:@/?".contains(&b) {
                out.push(b as char)
            } else {
                let _ = write!(out, "%{b:02X}");
            }
        }
        out
    }
}
