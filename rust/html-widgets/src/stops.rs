use std::{collections::HashMap, hash::Hash};
pub const ENDED: &str = "the widget engine process ended";
pub const EXCEEDED: &str = "the widget engine restart budget was exceeded";
pub const QUARANTINED: &str = "the widget content is quarantined";
pub fn service(reason: Option<&str>) -> bool {
    matches!(reason, Some(ENDED | EXCEEDED | QUARANTINED))
}

pub fn needs_script(html: &str) -> Result<bool, crate::Fallback> {
    let bytes = crate::ascii(html)?.as_bytes();
    for (i, &b) in bytes.iter().enumerate() {
        let rest = &bytes[i + 1..];
        if b == b'<'
            && rest.len() >= 6
            && rest[..6].eq_ignore_ascii_case(b"script")
            && !rest.get(6).is_some_and(|c| c.is_ascii_alphanumeric() || *c == b'_')
        {
            return Ok(true);
        }
        if (b.is_ascii_whitespace() || b == 11) && rest.len() >= 4 && rest[..2].eq_ignore_ascii_case(b"on") {
            let mut tail = rest[2..].iter().copied().peekable();
            if tail.next_if(u8::is_ascii_alphabetic).is_some()
                && tail.skip_while(u8::is_ascii_alphabetic).find(|c| !c.is_ascii_whitespace() && *c != 11) == Some(b'=')
            {
                return Ok(true);
            }
        }
    }
    Ok(false)
}

#[derive(Default)]
pub struct Crashes<K>(HashMap<K, usize>);
impl<K: Hash + Eq> Crashes<K> {
    pub fn record(&mut self, key: K) -> usize {
        let count = self.0.entry(key).or_default();
        *count = count.saturating_add(1);
        *count
    }

    pub fn reset(&mut self, key: &K) {
        self.0.remove(key);
    }

    pub fn reached_limit(&self, key: &K) -> bool {
        self.0.get(key).is_some_and(|&n| n >= 2)
    }
}
