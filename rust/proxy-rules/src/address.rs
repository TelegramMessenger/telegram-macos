pub fn ip_bytes(text: &str) -> Option<Vec<u8>> {
    version4(text).map(Vec::from).or_else(|| version6(text).map(Vec::from))
}

pub fn cidr(text: &str) -> Option<(Vec<u8>, usize)> {
    let (address, prefix) = text.split_once('/')?;
    let address = ip_bytes(address)?;
    if !prefix.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    let prefix: usize = prefix.parse().ok()?;
    (prefix <= address.len() * 8).then_some((address, prefix))
}

pub fn matches_network(address: &[u8], network: &[u8], prefix: usize) -> bool {
    if address.len() != network.len() || prefix > address.len() * 8 {
        return false;
    }
    let (full, rest) = (prefix / 8, prefix % 8);
    address[..full] == network[..full] && (rest == 0 || (address[full] ^ network[full]) >> (8 - rest) == 0)
}

fn version4(text: &str) -> Option<[u8; 4]> {
    let mut parts = text.split('.');
    let mut bytes = [0; 4];
    for byte in &mut bytes {
        let part = parts.next()?.as_bytes();
        let is_canonical = matches!(part, [b'0'] | [b'1'..=b'9', ..]) && part.iter().all(u8::is_ascii_digit);
        if part.len() > 3 || !is_canonical {
            return None;
        }
        *byte = u8::try_from(part.iter().fold(0_u16, |value, &digit| value * 10 + u16::from(digit - b'0'))).ok()?;
    }
    parts.next().is_none().then_some(bytes)
}

pub(crate) fn version6(text: &str) -> Option<[u8; 16]> {
    if !text.contains(':') {
        return None;
    }
    let (left, right) = match text.split_once("::") {
        Some((left, right)) if !right.contains("::") => (left, Some(right)),
        Some(_) => return None,
        None => (text, None),
    };
    let mut bytes = [0; 16];
    let used = groups(left, right.is_none(), &mut bytes)?;
    let Some(right) = right else { return (used == 16).then_some(bytes) };
    let mut tail = [0; 16];
    let count = groups(right, true, &mut tail)?;
    if used + count >= 16 {
        return None;
    }
    bytes[16 - count..].copy_from_slice(&tail[..count]);
    Some(bytes)
}

fn groups(side: &str, may_end_in_version4: bool, bytes: &mut [u8; 16]) -> Option<usize> {
    let mut used = 0;
    if side.is_empty() {
        return Some(used);
    }
    let mut parts = side.split(':').peekable();
    while let Some(part) = parts.next() {
        let end = may_end_in_version4 && parts.peek().is_none();
        if let Some(four) = version4(part).filter(|_| end) {
            bytes.get_mut(used..used + 4)?.copy_from_slice(&four);
            used += 4;
        } else if part.len() <= 4 && part.bytes().all(|byte| byte.is_ascii_hexdigit()) {
            let group = u16::from_str_radix(part, 16).ok()?;
            bytes.get_mut(used..used + 2)?.copy_from_slice(&group.to_be_bytes());
            used += 2;
        } else {
            return None;
        }
    }
    Some(used)
}
