use crate::{MAX_TEXT_BYTES, Refused, address::version6, plain};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Endpoint {
    pub host: String,
    pub port: u16,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Resolution {
    Direct,
    Socks5(Endpoint),
    Http(Endpoint),
    Unavailable,
}

pub(crate) fn is_space(byte: u8) -> bool {
    matches!(byte, 9..=13 | 32)
}

pub(crate) fn port(text: &str) -> Option<u16> {
    if !text.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    text.parse().ok().filter(|&port| port > 0)
}

pub fn strip_user_info(value: &str) -> Result<String, Refused> {
    plain(value, MAX_TEXT_BYTES)?;
    Ok(without_user_info(value))
}

fn without_user_info(value: &str) -> String {
    let start = value.find("://").map_or(0, |mark| mark + 3);
    let authority = &value[start..];
    let authority = &authority[..authority.find(['/', '?', '#']).unwrap_or(authority.len())];
    match authority.rfind('@') {
        Some(at) => format!("{}{}", &value[..start], &value[start + at + 1..]),
        None => value.to_owned(),
    }
}

pub fn socks_endpoint(text: &str, needs_scheme: bool) -> Result<Option<Endpoint>, Refused> {
    plain(text, MAX_TEXT_BYTES)?;
    Ok(socks(text, needs_scheme))
}

pub fn http_endpoint(text: &str, needs_scheme: bool) -> Result<Option<Endpoint>, Refused> {
    plain(text, MAX_TEXT_BYTES)?;
    Ok(http_proxy(text, needs_scheme))
}

fn socks(text: &str, needs_scheme: bool) -> Option<Endpoint> {
    endpoint(text, &["socks", "socks5", "socks5h"], 1080, needs_scheme)
}

fn http_proxy(text: &str, needs_scheme: bool) -> Option<Endpoint> {
    (without_user_info(text) == text).then(|| endpoint(text, &["http"], 80, needs_scheme))?
}

fn endpoint(text: &str, schemes: &[&str], usual: u16, needs_scheme: bool) -> Option<Endpoint> {
    let rest = match text.split_once("://") {
        Some((scheme, rest)) if schemes.iter().any(|name| name.eq_ignore_ascii_case(scheme)) => rest,
        Some(_) => return None,
        None if needs_scheme => return None,
        None => text,
    };
    if rest.bytes().any(|byte| byte <= 32 || byte == 127) {
        return None;
    }
    let mut address = &rest[..rest.find(['/', '?', '#']).unwrap_or(rest.len())];
    if let Some(at) = address.rfind('@') {
        address = &address[at + 1..];
    }
    let (host, tail) = if let Some(inside) = address.strip_prefix('[') {
        let (host, tail) = inside.split_once(']')?;
        version6(host)?;
        (host, tail)
    } else {
        let (host, tail) = address.split_at(address.find(':').unwrap_or(address.len()));
        if host.is_empty() || host.contains(['[', ']']) {
            return None;
        }
        (host, tail)
    };
    let port = if tail.is_empty() { usual } else { port(tail.strip_prefix(':')?)? };
    Some(Endpoint { host: host.to_owned(), port })
}

pub fn parse_proxy_string(raw: &str, scheme: &str) -> Result<Resolution, Refused> {
    plain(raw, MAX_TEXT_BYTES)?;
    plain(scheme, MAX_TEXT_BYTES)?;
    let words = |text| {
        <str>::split(text, |letter: char| u8::try_from(letter).is_ok_and(is_space)).filter(|word| !word.is_empty())
    };
    let finished = |http: Option<Endpoint>, skips: bool| match http {
        Some(endpoint) => Resolution::Http(endpoint),
        None if skips => Resolution::Unavailable,
        None => Resolution::Direct,
    };
    let (mut http, mut skips) = (None, false);
    for entry in raw.split(';') {
        let tokens: Vec<&str> = words(entry).collect();
        let Some(&first) = tokens.first() else { continue };
        let is = |name: &str| first.eq_ignore_ascii_case(name);
        if is("SOCKS5") || is("SOCKS") {
            if let Some(endpoint) = tokens.get(1).and_then(|token| socks(token, false)) {
                return Ok(Resolution::Socks5(endpoint));
            }
            skips = true;
        } else if ["PROXY", "HTTP", "HTTPS", "SOCKS4", "SOCKS4A"].into_iter().any(is) {
            if is("PROXY") || is("HTTP") {
                http = http.or_else(|| tokens.get(1).and_then(|token| http_proxy(token, false)));
            }
            skips = true;
        } else {
            for token in tokens {
                if token.eq_ignore_ascii_case("DIRECT") {
                    return Ok(finished(http, skips));
                }
                if let Some((kind, value)) = token.split_once('=') {
                    let kind = kind.to_ascii_lowercase();
                    let is_socks = matches!(kind.as_str(), "socks" | "socks5" | "socks5h");
                    if let Some(endpoint) = is_socks.then(|| socks(value, false)).flatten() {
                        return Ok(Resolution::Socks5(endpoint));
                    }
                    if kind == scheme {
                        http = http.or_else(|| http_proxy(value, false));
                    }
                    skips |= is_socks || kind == scheme;
                } else if let Some(endpoint) = socks(token, true) {
                    return Ok(Resolution::Socks5(endpoint));
                } else {
                    http = http.or_else(|| http_proxy(token, false));
                    skips = true;
                }
            }
        }
    }
    Ok(finished(http, skips))
}
