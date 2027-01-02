use crate::query::Query;
use crate::text::{after, eq_lowercased, is_blank, split, until, without_last_slash};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SendGrams {
    Wallet,
    Staking,
    Invalid,
    ToName(String, Option<i64>),
    ToAddress(String, Option<i64>),
}

pub(crate) const PATH: &str = "sendgrams";

pub(crate) fn is_staking(address: &str) -> bool {
    let path = until(address, &['?', '#']);
    eq_lowercased(path, "sendgrams/stake") || eq_lowercased(path, "sendgrams/stake/")
}

pub(crate) fn is_web_path(address: &str) -> bool {
    let mut path = until(address, &['?']);
    while let Some(shorter) = without_last_slash(path) {
        path = shorter;
    }
    eq_lowercased(path, PATH)
}

fn amount(text: &str) -> Option<i64> {
    let mut parts = split(text, '.');
    let (whole, fraction) = (parts.next()?, parts.next());
    let is_plain = |part: &str| !part.is_empty() && part.bytes().all(|byte| byte.is_ascii_digit());
    if parts.next().is_some() || !is_plain(whole) || fraction.is_some_and(|part| !is_plain(part) || part.len() > 9) {
        return None;
    }
    let mut frac = 0i64;
    if let Some(part) = fraction {
        let mut scale = 100_000_000i64;
        for byte in part.bytes() {
            frac += i64::from(byte - b'0') * scale;
            scale /= 10;
        }
    }
    let value = whole.parse::<i64>().ok()?.checked_mul(1_000_000_000)?.checked_add(frac)?;
    (value > 0).then_some(value)
}

impl SendGrams {
    pub(crate) fn read(query: &Query) -> Self {
        let recipient = query.get("to").unwrap_or("").trim_matches(is_blank);
        let amount_text = query.filled("amount");
        if recipient.is_empty() {
            return if amount_text.is_none() { Self::Wallet } else { Self::Invalid };
        }
        let amount = amount_text.map(amount);
        if amount == Some(None) {
            return Self::Invalid;
        }
        let amount = amount.flatten();
        let is_word =
            |text: &str, others: &[u8]| text.bytes().all(|byte| byte.is_ascii_alphanumeric() || others.contains(&byte));
        match after(recipient, "@") {
            Some(name) if !name.is_empty() && is_word(name, b"_") => Self::ToName(name.to_owned(), amount),
            None if (48..=68).contains(&recipient.len()) && is_word(recipient, b"-_:") => {
                Self::ToAddress(recipient.to_owned(), amount)
            }
            _ => Self::Invalid,
        }
    }
}
