pub(crate) fn telegram_host(host: &str) -> bool {
    ["t.me", "telegram.me", "telegram.dog"].iter().any(|name| host.eq_ignore_ascii_case(name))
}

#[derive(Debug, PartialEq)]
pub struct NotAscii;

pub fn grant<'a>(scheme: &str, host: Option<&str>, grants: &'a [&str]) -> Result<Option<&'a str>, NotAscii> {
    if !scheme.is_ascii() || host.is_some_and(|s| !s.is_ascii()) || grants.iter().any(|s| !s.is_ascii()) {
        return Err(NotAscii);
    }
    let telegram = grants.contains(&"links:telegram").then_some("links:telegram");
    if scheme.eq_ignore_ascii_case("tg") {
        return Ok(telegram);
    }
    let Some(host) = host else { return Ok(None) };
    if telegram_host(host) && telegram.is_some() {
        return Ok(telegram);
    }
    let exact = grants.iter().copied().find(|g| {
        g.strip_prefix("links:")
            .is_some_and(|name| !name.bytes().any(|b| b.is_ascii_uppercase()) && name.eq_ignore_ascii_case(host))
    });
    Ok(exact.or_else(|| grants.contains(&"links:*").then_some("links:*")))
}

fn domain(host: &str) -> bool {
    let Some((_, tld)) = host.rsplit_once('.') else { return false };
    host.len() <= 253
        && tld.as_bytes().first().is_some_and(u8::is_ascii_lowercase)
        && !matches!(tld, "local" | "localhost" | "internal" | "test" | "invalid" | "home" | "lan")
        && host.split('.').all(|label| {
            (1..=63).contains(&label.len())
                && !label.starts_with('-')
                && !label.ends_with('-')
                && label.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
        })
}

pub fn external(
    raw: &str,
    scheme: &str,
    host: &str,
    credentials: bool,
    fragment: bool,
    port: bool,
) -> Result<bool, NotAscii> {
    if raw.len() > 2048 || credentials {
        return Ok(false);
    }
    if !raw.is_ascii() || !scheme.is_ascii() || !host.is_ascii() {
        return Err(NotAscii);
    }
    if raw.bytes().any(|b| b.is_ascii_control() || b == b'\\') {
        return Ok(false);
    }
    let host = host.to_ascii_lowercase();
    Ok(match scheme.to_ascii_lowercase().as_str() {
        "http" | "https" => domain(&host),
        "tg" => {
            !fragment
                && !port
                && host != "plugin"
                && (1..=32).contains(&host.len())
                && host.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-'))
        }
        _ => false,
    })
}
