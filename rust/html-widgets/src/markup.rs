use crate::{Fallback, ascii};

pub fn contains_body(text: impl AsRef<[u8]>) -> bool {
    text.as_ref().windows(5).any(|s| s[0] == b'<' && s[1..].eq_ignore_ascii_case(b"body"))
}

pub fn wrap(body: &str, dark: bool, outgoing: bool, keys: &[&str]) -> Result<String, Fallback> {
    if contains_body(body) {
        let start = body.trim_start_matches(char::is_whitespace);
        if !body[..body.len() - start.len()].is_ascii() {
            return Err(Fallback::SwiftText);
        }
        ascii(start.get(..10).unwrap_or(start))?;
        return Ok(if start.as_bytes().get(..9).is_some_and(|s| s.eq_ignore_ascii_case(b"<!doctype")) {
            body.into()
        } else {
            format!("<!doctype html>{body}")
        });
    }
    let theme = if dark { "dark" } else { "light" };
    let side = if outgoing { "out" } else { "in" };
    let mut result = format!("<!doctype html><body class=\"lc-{theme} lc-{side}");
    for key in keys {
        result.push_str(" on-");
        result.push_str(key)
    }
    result.push_str("\">");
    result.push_str(body);
    Ok(result)
}

pub fn escape(text: &str) -> String {
    let mut result = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '&' => result.push_str("&amp;"),
            '<' => result.push_str("&lt;"),
            '>' => result.push_str("&gt;"),
            '\n' => result.push_str("<br>"),
            _ => result.push(c),
        }
    }
    result
}
