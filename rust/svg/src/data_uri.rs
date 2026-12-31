fn is_ascii_space(byte: u8) -> bool {
    byte == b' ' || (9..=13).contains(&byte)
}

fn hex_value(byte: u8) -> Option<u8> {
    match byte {
        b'0'..=b'9' => Some(byte - b'0'),
        b'a'..=b'f' => Some(byte - b'a' + 10),
        b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    }
}

const BASE64_INVALID: u8 = 0xFF;
const BASE64_TABLE: [u8; 256] = {
    let mut table = [BASE64_INVALID; 256];
    let mut i = 0u8;
    while i < 26 {
        table[(b'A' + i) as usize] = i;
        table[(b'a' + i) as usize] = i + 26;
        i += 1;
    }
    let mut d = 0u8;
    while d < 10 {
        table[(b'0' + d) as usize] = d + 52;
        d += 1;
    }
    table[b'+' as usize] = 62;
    table[b'/' as usize] = 63;
    table
};

fn decode_base64_clean(clean: &[u8]) -> Option<Vec<u8>> {
    if clean.len() % 4 == 1 {
        return None;
    }
    let mut out = Vec::with_capacity((clean.len() / 4) * 3 + 3);
    let chunks = clean.chunks_exact(4);
    let remainder = chunks.remainder();
    for chunk in chunks {
        let a = BASE64_TABLE[usize::from(chunk[0])];
        let b = BASE64_TABLE[usize::from(chunk[1])];
        let c = BASE64_TABLE[usize::from(chunk[2])];
        let d = BASE64_TABLE[usize::from(chunk[3])];
        if (a | b | c | d) >= 64 {
            return None;
        }
        out.push((a << 2) | (b >> 4));
        out.push((b << 4) | (c >> 2));
        out.push((c << 6) | d);
    }
    match remainder {
        [] => {}
        [c0, c1] => {
            let a = BASE64_TABLE[usize::from(*c0)];
            let b = BASE64_TABLE[usize::from(*c1)];
            if (a | b) >= 64 {
                return None;
            }
            out.push((a << 2) | (b >> 4));
        }
        [c0, c1, c2] => {
            let a = BASE64_TABLE[usize::from(*c0)];
            let b = BASE64_TABLE[usize::from(*c1)];
            let c = BASE64_TABLE[usize::from(*c2)];
            if (a | b | c) >= 64 {
                return None;
            }
            out.push((a << 2) | (b >> 4));
            out.push((b << 4) | (c >> 2));
        }
        _ => return None,
    }
    Some(out)
}

fn decode_base64(input: &[u8]) -> Option<Vec<u8>> {
    let trimmed = input.strip_suffix(b"==").or_else(|| input.strip_suffix(b"=")).unwrap_or(input);
    if let Some(fast) = decode_base64_clean(trimmed) {
        return Some(fast);
    }
    let mut clean = Vec::with_capacity(input.len());
    for &byte in input {
        if !is_ascii_space(byte) && byte != b'=' {
            clean.push(byte);
        }
    }
    decode_base64_clean(&clean)
}

pub fn decode_data_uri(uri: &[u8]) -> Option<Vec<u8>> {
    if uri.len() < 5 || !uri[..5].eq_ignore_ascii_case(b"data:") {
        return None;
    }
    let comma = uri.iter().position(|&byte| byte == b',')?;
    let head: Vec<u8> = uri[..comma]
        .iter()
        .copied()
        .filter(|&byte| !is_ascii_space(byte))
        .map(|byte| byte.to_ascii_lowercase())
        .collect();
    let tail = &head[head.len().saturating_sub(16)..];
    let is_base64 = tail.ends_with(b";base64");
    let raw = &uri[comma + 1..];
    if !raw.contains(&b'%') {
        return if is_base64 { decode_base64(raw) } else { Some(raw.to_vec()) };
    }
    let mut body = Vec::with_capacity(raw.len());
    let mut index = 0;
    while index < raw.len() {
        if raw[index] == b'%'
            && index + 2 < raw.len()
            && let (Some(hi), Some(lo)) = (hex_value(raw[index + 1]), hex_value(raw[index + 2]))
        {
            body.push((hi << 4) | lo);
            index += 3;
        } else {
            body.push(raw[index]);
            index += 1;
        }
    }
    if is_base64 { decode_base64(&body) } else { Some(body) }
}
