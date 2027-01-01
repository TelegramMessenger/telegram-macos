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
