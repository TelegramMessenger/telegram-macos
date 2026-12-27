use crate::address::{cidr, ip_bytes, matches_network};
use crate::endpoint::{is_space, port};
use crate::{MAX_HOST_BYTES, MAX_TEXT_BYTES, Refused, plain};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Style {
    Environment,
    Windows,
}

#[derive(Clone, Copy, Debug)]
pub struct Target<'a> {
    pub scheme: &'a str,
    pub host: &'a str,
    pub port: Option<u16>,
}

struct Named<'a> {
    scheme: &'a str,
    name: String,
    address: Option<Vec<u8>>,
    port: Option<u16>,
}

pub fn bypasses(target: Target, list: &str, style: Style) -> Result<bool, Refused> {
    plain(list, MAX_TEXT_BYTES)?;
    plain(target.host, MAX_HOST_BYTES)?;
    plain(target.scheme, MAX_HOST_BYTES)?;
    if target.host.contains("\r\n") {
        return Err(Refused);
    }
    let mut name = target.host.to_ascii_lowercase();
    if name.ends_with('.') {
        name.pop();
    }
    let address = ip_bytes(&name);
    let target = Named { scheme: target.scheme, name, address, port: target.port };
    let delimiter = if style == Style::Environment { b',' } else { b';' };
    let mut rules =
        list.split(|letter: char| u8::try_from(letter).is_ok_and(|byte| byte == delimiter || is_space(byte)));
    Ok(rules.any(|rule| !rule.is_empty() && matches_rule(rule, &target, style)))
}

fn matches_rule(token: &str, target: &Named, style: Style) -> bool {
    let lowered;
    let mut rule = token;
    let host = target.name.as_str();
    match style {
        Style::Environment => {
            if rule == "*" {
                return true;
            }
        }
        Style::Windows => {
            lowered = token.to_ascii_lowercase();
            rule = &lowered;
            if rule == "<local>" {
                if host.contains(':') {
                    return target.address.as_deref().is_some_and(|bytes| {
                        bytes.len() == 16 && bytes[15] == 1 && bytes[..15].iter().all(|&byte| byte == 0)
                    });
                }
                return !host.contains('.');
            }
            if let Some((scheme, rest)) = rule.split_once("://") {
                if target.scheme != scheme {
                    return false;
                }
                rule = rest;
            }
            rule = &rule[..rule.find('/').unwrap_or(rule.len())];
        }
    }
    let Some((mut rule_host, rule_port, bracketed)) = split_host_and_port(rule, style) else { return false };
    if rule_port.is_some_and(|rule_port| target.port != Some(rule_port)) {
        return false;
    }
    if !bracketed || style == Style::Windows {
        rule_host = rule_host.strip_suffix('.').unwrap_or(rule_host);
    }
    if rule_host.is_empty() {
        return false;
    }
    if let Some(address) = ip_bytes(rule_host) {
        return target.address.as_ref() == Some(&address);
    }
    match style {
        Style::Environment => {
            if bracketed {
                return false;
            }
            if rule_host.contains('/') {
                let (Some((network, prefix)), Some(address)) = (cidr(rule_host), &target.address) else { return false };
                return matches_network(address, &network, prefix);
            }
            if rule_host.contains([':', '[', ']', '@', ',']) {
                return false;
            }
            let rule_host = rule_host.strip_prefix('.').unwrap_or(rule_host);
            if rule_host.is_empty() || rule_host.starts_with('.') || target.address.is_some() {
                return false;
            }
            let start = host.len().checked_sub(rule_host.len());
            start.is_some_and(|start| {
                host.as_bytes()[start..].eq_ignore_ascii_case(rule_host.as_bytes())
                    && (start == 0 || host.as_bytes()[start - 1] == b'.')
            })
        }
        Style::Windows => {
            if rule_host.starts_with('.') {
                host.ends_with(rule_host)
            } else if rule_host.contains(['*', '?']) {
                wildcard(rule_host.as_bytes(), host.as_bytes())
            } else {
                host == rule_host
            }
        }
    }
}

fn split_host_and_port(text: &str, style: Style) -> Option<(&str, Option<u16>, bool)> {
    if let Some(inside) = text.strip_prefix('[') {
        let (inside, tail) = inside.split_once(']')?;
        if tail.is_empty() {
            return Some((inside, None, true));
        }
        return Some((inside, Some(port(tail.strip_prefix(':')?)?), true));
    }
    match style {
        Style::Environment => {
            let dotted = text.strip_suffix('.').unwrap_or(text);
            if (dotted.contains('/') && cidr(dotted).is_some()) || ip_bytes(dotted).is_some() {
                return Some((dotted, None, false));
            }
            if let Some((base, end)) = text.rsplit_once(':') {
                let end = port(end)?;
                if base.contains(':') && !base.contains('/') && crate::address::version6(base).is_some() {
                    return None;
                }
                return Some((base, Some(end), false));
            }
        }
        Style::Windows => {
            if let Some((base, end)) = text.split_once(':').filter(|(_, end)| !end.contains(':'))
                && let Some(end) = port(end)
            {
                return Some((base, Some(end), false));
            }
        }
    }
    Some((text, None, false))
}

fn wildcard(pattern: &[u8], text: &[u8]) -> bool {
    let (mut at, mut read, mut resumed) = (0, 0, 0);
    let mut star = None;
    while read < text.len() {
        if at < pattern.len() && (pattern[at] == b'?' || pattern[at] == text[read]) {
            (at, read) = (at + 1, read + 1);
        } else if at < pattern.len() && pattern[at] == b'*' {
            (star, resumed, at) = (Some(at), read, at + 1);
        } else if let Some(star) = star {
            (at, resumed) = (star + 1, resumed + 1);
            read = resumed;
        } else {
            return false;
        }
    }
    pattern[at..].iter().all(|&letter| letter == b'*')
}
