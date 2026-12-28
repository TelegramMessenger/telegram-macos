use loom_bridge::{LoomBridgeAnswer, border, bytes};
use telegram_proxy_rules::{
    Endpoint, Resolution, Style, Target, bypasses, cidr, http_endpoint, ip_bytes, matches_network,
    parse_proxy_string, socks_endpoint, strip_user_info,
};

border! {
    answer telegram_proxy_rules_endpoint = run_endpoint;
}

border! {
    fill telegram_proxy_rules_check = run_check;
}

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&head, tail) = rest.split_first()?;
    *rest = tail;
    Some(head)
}

fn read_u16(rest: &mut &[u8]) -> Option<u16> {
    let (head, tail) = rest.split_first_chunk::<2>()?;
    *rest = tail;
    Some(u16::from_le_bytes(*head))
}

fn read_u32(rest: &mut &[u8]) -> Option<usize> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    usize::try_from(u32::from_le_bytes(*head)).ok()
}

fn read_i64(rest: &mut &[u8]) -> Option<i64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(i64::from_le_bytes(*head))
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    let len = read_u32(rest)?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    std::str::from_utf8(head).ok()
}

fn push_endpoint(out: &mut Vec<u8>, tag: u8, endpoint: Endpoint) {
    out.push(tag);
    out.extend_from_slice(&endpoint.port.to_le_bytes());
    out.extend_from_slice(endpoint.host.as_bytes());
}

pub fn run_check(op: u64, mut input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    match op {
        0 if out.len() >= 17 => {
            if let Ok(text) = std::str::from_utf8(input)
                && let Some(addr) = ip_bytes(text)
            {
                out[0] = addr.len() as u8;
                out[1..1 + addr.len()].copy_from_slice(&addr);
            } else {
                out[0] = 0;
            }
            true
        }
        1 if out.len() >= 18 => {
            if let Ok(text) = std::str::from_utf8(input)
                && let Some((addr, prefix)) = cidr(text)
            {
                out[0] = addr.len() as u8;
                out[1] = prefix as u8;
                out[2..2 + addr.len()].copy_from_slice(&addr);
            } else {
                out[0] = 0;
            }
            true
        }
        2 => {
            let Some(addr_len) = read_u8(&mut input).map(usize::from) else { return false };
            let Some((addr, tail)) = input.split_at_checked(addr_len) else { return false };
            input = tail;
            let Some(net_len) = read_u8(&mut input).map(usize::from) else { return false };
            let Some((net, tail)) = input.split_at_checked(net_len) else { return false };
            input = tail;
            let Some(prefix) = read_i64(&mut input) else { return false };
            if !input.is_empty() {
                return false;
            }
            out[0] = match usize::try_from(prefix) {
                Ok(p) => u8::from(matches_network(addr, net, p)),
                Err(_) => 0,
            };
            true
        }
        3 => {
            let Some(style_tag) = read_u8(&mut input) else { return false };
            let style = match style_tag {
                0 => Style::Environment,
                1 => Style::Windows,
                _ => return false,
            };
            let Some(has_port) = read_u8(&mut input) else { return false };
            let Some(port) = read_u16(&mut input) else { return false };
            let Some(scheme) = read_str(&mut input) else { return false };
            let Some(host) = read_str(&mut input) else { return false };
            let Some(list) = read_str(&mut input) else { return false };
            if !input.is_empty() {
                return false;
            }
            let target = Target { scheme, host, port: (has_port != 0).then_some(port) };
            out[0] = u8::from(bypasses(target, list, style).unwrap_or(false));
            true
        }
        _ => false,
    }
}

pub fn run_endpoint(op: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match op {
        0 | 1 => {
            let needs_scheme = read_u8(&mut input)? != 0;
            let text = std::str::from_utf8(input).ok()?;
            let result = if op == 0 {
                socks_endpoint(text, needs_scheme)
            } else {
                http_endpoint(text, needs_scheme)
            };
            let mut out = Vec::new();
            match result.ok().flatten() {
                Some(ep) => push_endpoint(&mut out, 1, ep),
                None => out.push(0),
            }
            Some(out)
        }
        2 => {
            let text = std::str::from_utf8(input).ok()?;
            let mut out = Vec::new();
            match strip_user_info(text) {
                Ok(stripped) => {
                    out.push(1);
                    out.extend_from_slice(stripped.as_bytes());
                }
                Err(_) => out.push(0),
            }
            Some(out)
        }
        3 => {
            let scheme = read_str(&mut input)?;
            let raw = read_str(&mut input)?;
            if !input.is_empty() {
                return None;
            }
            let mut out = Vec::new();
            match parse_proxy_string(raw, scheme) {
                Ok(Resolution::Direct) => out.push(0),
                Ok(Resolution::Socks5(ep)) => push_endpoint(&mut out, 1, ep),
                Ok(Resolution::Http(ep)) => push_endpoint(&mut out, 2, ep),
                Ok(Resolution::Unavailable) | Err(_) => out.push(3),
            }
            Some(out)
        }
        _ => None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let kept = loom_bridge::find::<Vec<u8>>(id)?;
        Some((*kept).clone())
    }

    #[test]
    fn checks_ip_cidr_bypass_and_proxy_string() {
        let mut out = [0u8; 18];
        assert!(run_check(0, b"::1", &mut out));
        assert_eq!(out[0], 16);
        assert_eq!(out[16], 1);

        assert!(run_check(1, b"10.20.0.0/12", &mut out));
        assert_eq!(out[0], 4);
        assert_eq!(out[1], 12);

        let mut req = Vec::new();
        req.extend_from_slice(&5u32.to_le_bytes());
        req.extend_from_slice(b"https");
        let raw = b"SOCKS [2001:db8::1]:9050";
        req.extend_from_slice(&(raw.len() as u32).to_le_bytes());
        req.extend_from_slice(raw);
        let parsed = bytes_of(run_endpoint(3, &req)).unwrap();
        assert_eq!(parsed[0], 1);
        assert_eq!(u16::from_le_bytes([parsed[1], parsed[2]]), 9050);
        assert_eq!(&parsed[3..], b"2001:db8::1");
    }
}
