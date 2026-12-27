use crate::Error;
use crate::json::{Document, Value};
use telegram_characters::cluster_end;

const MAX_TEXT: usize = 256;
const DIGEST_CHARACTERS: usize = 64;
const INTEGER_END: f64 = 9_223_372_036_854_775_808.0;

pub(crate) fn document(bytes: &[u8], limit: usize) -> Result<Document<'_>, Error> {
    let document = if bytes.len() > limit { None } else { Document::read(bytes) };
    document
        .filter(|document| document.root().members().is_some())
        .ok_or_else(|| Error::new(format!("not a JSON object of at most {limit} bytes")))
}

pub(crate) fn string(value: Option<Value>, key: &str) -> Result<String, Error> {
    value
        .and_then(Value::text)
        .filter(|text| !text.is_empty() && text.len() <= MAX_TEXT)
        .map(String::from)
        .ok_or_else(|| Error::new(format!("{key} is missing")))
}

pub(crate) fn integer(value: Option<Value>, key: &str) -> Result<i64, Error> {
    value
        .and_then(Value::number)
        .filter(|number| number.trunc() == *number && (0.0..INTEGER_END).contains(number))
        .map(|number| number as i64)
        .ok_or_else(|| Error::new(format!("{key} is not a whole number")))
}

pub(crate) fn flag(value: Option<Value>) -> bool {
    value.is_some_and(|value| value.flag() == Some(true) || value.number() == Some(1.0))
}

pub(crate) fn is_text(value: Option<Value>, expected: &str) -> bool {
    value.and_then(Value::text).is_some_and(|text| text == expected)
}

pub(crate) fn objects<'a, const COUNT: usize>(
    list: Option<Value<'a>>,
    limit: usize,
    names: [&str; COUNT],
) -> Option<Vec<[Option<Value<'a>>; COUNT]>> {
    let mut objects = Vec::new();
    for item in list?.items()? {
        if objects.len() == limit {
            return None;
        }
        objects.push(item.fields(names)?);
    }
    Some(objects)
}

pub(crate) fn has_digest_length(text: &str) -> bool {
    first_characters(text, DIGEST_CHARACTERS) == text && first_characters(text, DIGEST_CHARACTERS - 1) != text
}

pub(crate) fn first_characters(text: &str, count: usize) -> &str {
    if text.is_ascii() && !text.contains('\r') {
        return text.get(..count).unwrap_or(text);
    }
    let end = (0..count).fold(0, |end, _| cluster_end(text, end));
    text.get(..end).unwrap_or(text)
}

pub(crate) fn lowercase(mut text: String) -> String {
    if text.is_ascii() {
        text.make_ascii_lowercase();
        text
    } else {
        let mut result = String::with_capacity(text.len());
        for ch in text.chars() {
            if ch.is_ascii() {
                result.push(ch.to_ascii_lowercase());
            } else {
                result.extend(ch.to_lowercase());
            }
        }
        result
    }
}
