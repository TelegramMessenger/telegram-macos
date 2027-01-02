use std::borrow::Cow;
use crate::text::{
    clamped_number, decoded_value, duration, find, lowercased, poll_option, replaced_cow, split, split_found,
};

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Query {
    pub values: Vec<(String, String)>,
    pub flags: Vec<String>,
}

impl Query {
    pub fn read(address: &str, is_form: bool) -> Self {
        let mut query = Self::default();
        let start = find(address, "?").map_or(0, |at| at + 1);
        for part in split_found(&address[start..], '&') {
            let key = split(part, '=').next().unwrap_or(part);
            let name = lowercased(key);
            if key.len() == part.len() {
                query.flags.push(name);
                continue;
            }
            let value = &part[key.len() + 1..];
            let value = if is_form || name == "text" { replaced_cow(value, '+', " ") } else { Cow::Borrowed(value) };
            query.values.push((name, decoded_value(value)));
        }
        query
    }

    pub(crate) fn get(&self, key: &str) -> Option<&str> {
        self.values.iter().rev().find(|(name, _)| name == key).map(|(_, value)| value.as_str())
    }

    pub(crate) fn owned(&self, key: &str) -> Option<String> {
        self.get(key).map(str::to_owned)
    }

    pub(crate) fn filled(&self, key: &str) -> Option<&str> {
        self.get(key).filter(|value| !value.is_empty())
    }

    pub(crate) fn number(&self, key: &str) -> Option<i32> {
        self.get(key).map(clamped_number)
    }

    pub(crate) fn poll_option(&self) -> Option<Vec<u8>> {
        self.get("option").and_then(poll_option)
    }

    pub(crate) fn duration(&self) -> Option<i32> {
        self.get("t").and_then(duration)
    }

    pub(crate) fn has_flag(&self, key: &str) -> bool {
        self.flags.iter().any(|flag| flag == key) || self.get(key) == Some("")
    }

    pub(crate) fn has_call_flag(&self) -> bool {
        ["voicechat", "videochat", "livestream"].iter().any(|key| self.has_flag(key))
    }
}
