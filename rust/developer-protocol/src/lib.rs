#![forbid(unsafe_code)]

mod arguments;
mod commands;
mod instructions;
mod mcp;

pub use arguments::valid_screen_id;

use loom_mini_app_rules::json::{self, Json};
use std::sync::LazyLock;

static ARGUMENTS: LazyLock<Json> = LazyLock::new(|| resource(include_str!("Arguments.json")));

fn resource(text: &str) -> Json {
    json::parse(text.as_bytes()).unwrap_or(Json::Null)
}

fn text(value: &str) -> Json {
    Json::String(value.to_owned())
}

fn object<'a>(pairs: impl IntoIterator<Item = (&'a str, Json)>) -> Json {
    Json::Object(pairs.into_iter().map(|(key, value)| (key.to_owned(), value)).collect())
}

fn pairs(value: Option<&Json>) -> &[(String, Json)] {
    match value {
        Some(Json::Object(pairs)) => pairs,
        _ => &[],
    }
}

fn words(mut input: &[u8]) -> Option<Vec<&str>> {
    let mut words = Vec::new();
    while !input.is_empty() {
        let (length, rest) = input.split_first_chunk::<4>()?;
        let (word, rest) = rest.split_at_checked(u32::from_le_bytes(*length) as usize)?;
        words.push(std::str::from_utf8(word).ok()?);
        input = rest;
    }
    Some(words)
}

fn reply(value: Json) -> Vec<u8> {
    value.written().replace('\u{feff}', "\\ufeff").into_bytes()
}

pub fn answer(input: &[u8]) -> Option<Vec<u8>> {
    let (operation, body) = input.split_first()?;
    if *operation == 4 {
        let (initialized, request) = body.split_first()?;
        return mcp::respond(request, *initialized != 0).map(reply);
    }
    let words = words(body)?;
    match (operation, words.as_slice()) {
        (0, [method]) => ARGUMENTS.get(method).map(Json::written).map(String::into_bytes),
        (1, [method, params @ ..]) => arguments::validate(method, params).then(|| b"true".to_vec()),
        (2, words) => commands::parse(words).map(reply),
        (3, []) => Some(reply(text(&commands::usage()))),
        (5, [value]) => valid_screen_id(value).then(|| b"true".to_vec()),
        _ => None,
    }
}
