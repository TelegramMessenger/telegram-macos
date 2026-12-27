use crate::links::telegram_host;

#[derive(Debug, PartialEq)]
pub enum Refusal {
    NoInvoice,
    UnknownBot,
    OtherBot,
    NotStars,
    Recurring,
}

pub struct Invoice<'a> {
    pub bot_id: i64,
    pub currency: &'a str,
    pub amount: i64,
    pub recurring: bool,
}

pub fn verify(invoice: Option<&Invoice<'_>>, declared_bot: Option<i64>) -> Result<(), Refusal> {
    let invoice = invoice.filter(|i| i.amount > 0).ok_or(Refusal::NoInvoice)?;
    let bot = declared_bot.filter(|&id| id != 0).ok_or(Refusal::UnknownBot)?;
    if invoice.bot_id != bot {
        Err(Refusal::OtherBot)
    } else if invoice.currency != "XTR" {
        Err(Refusal::NotStars)
    } else if invoice.recurring {
        Err(Refusal::Recurring)
    } else {
        Ok(())
    }
}

#[derive(Debug, PartialEq)]
pub enum LinkError {
    Invalid,
    NeedsUrlComponents,
}

pub fn slug(link: &str) -> Result<&str, LinkError> {
    use LinkError::*;
    if !(1..=256).contains(&link.len()) {
        return Err(Invalid);
    }
    if !link.is_ascii() || link.contains('%') {
        return Err(NeedsUrlComponents);
    }
    let candidate = if link.get(..3).is_some_and(|s| s.eq_ignore_ascii_case("tg:")) {
        let (host, value) = link[3..].strip_prefix("//").and_then(|s| s.split_once("?slug=")).ok_or(Invalid)?;
        if host.ends_with(':') {
            return Err(NeedsUrlComponents);
        }
        if !host.eq_ignore_ascii_case("invoice") {
            return Err(Invalid);
        }
        value
    } else {
        let web = if link.get(..8).is_some_and(|s| s.eq_ignore_ascii_case("https://")) {
            &link[8..]
        } else if link.contains("://") {
            return Err(Invalid);
        } else {
            link
        };
        let (host, path) = web.split_once('/').ok_or(Invalid)?;
        if host.ends_with(':') {
            return Err(NeedsUrlComponents);
        }
        if !telegram_host(host) {
            return Err(Invalid);
        }
        path.strip_prefix('$').or_else(|| path.strip_prefix("invoice/")).ok_or(Invalid)?
    };
    if (1..=128).contains(&candidate.len())
        && candidate.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
    {
        Ok(candidate)
    } else {
        Err(Invalid)
    }
}
