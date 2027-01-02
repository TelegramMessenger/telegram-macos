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

const BASE64_ERROR: u32 = 0x8000_0000;

const fn make_base64_table(position: usize) -> [u32; 256] {
    let mut table = [BASE64_ERROR; 256];
    let mut i = 0usize;
    while i < 256 {
        let value = BASE64_TABLE[i];
        if value < 64 {
            table[i] = match position {
                0 => u32::from_le_bytes([value << 2, 0, 0, 0]),
                1 => u32::from_le_bytes([value >> 4, value << 4, 0, 0]),
                2 => u32::from_le_bytes([0, value >> 2, value << 6, 0]),
                _ => u32::from_le_bytes([0, 0, value, 0]),
            };
        }
        i += 1;
    }
    table
}

const B64_0: [u32; 256] = make_base64_table(0);
const B64_1: [u32; 256] = make_base64_table(1);
const B64_2: [u32; 256] = make_base64_table(2);
const B64_3: [u32; 256] = make_base64_table(3);

fn decode_base64_tail(remainder: &[u8]) -> Option<([u8; 2], usize)> {
    match remainder {
        [] => Some(([0, 0], 0)),
        [c0, c1] => {
            let v = B64_0[usize::from(*c0)] | B64_1[usize::from(*c1)];
            (v < BASE64_ERROR).then_some(([v as u8, 0], 1))
        }
        [c0, c1, c2] => {
            let v = B64_0[usize::from(*c0)] | B64_1[usize::from(*c1)] | B64_2[usize::from(*c2)];
            let bytes = v.to_le_bytes();
            (v < BASE64_ERROR).then_some(([bytes[0], bytes[1]], 2))
        }
        _ => None,
    }
}

fn decode_base64_clean(clean: &[u8]) -> Option<Vec<u8>> {
    let extra = match clean.len() % 4 {
        0 => 0,
        2 => 1,
        3 => 2,
        _ => return None,
    };
    let full = clean.len() / 4;
    let body_len = full * 3;
    if clean.len() < 64 {
        let mut out = Vec::with_capacity(body_len + extra);
        let (chunks, remainder) = clean.as_chunks::<4>();
        for chunk in chunks {
            let v = B64_0[usize::from(chunk[0])]
                | B64_1[usize::from(chunk[1])]
                | B64_2[usize::from(chunk[2])]
                | B64_3[usize::from(chunk[3])];
            if v >= BASE64_ERROR {
                return None;
            }
            out.extend_from_slice(&v.to_le_bytes()[..3]);
        }
        let (end, count) = decode_base64_tail(remainder)?;
        out.extend_from_slice(&end[..count]);
        return Some(out);
    }
    let mut out = vec![0u8; body_len + extra];
    let (groups, tail) = clean.as_chunks::<16>();
    let (dst_groups, dst_tail) = out[..body_len].as_chunks_mut::<12>();
    for (g, dst) in groups.iter().zip(dst_groups) {
        let v0 = B64_0[usize::from(g[0])]
            | B64_1[usize::from(g[1])]
            | B64_2[usize::from(g[2])]
            | B64_3[usize::from(g[3])];
        let v1 = B64_0[usize::from(g[4])]
            | B64_1[usize::from(g[5])]
            | B64_2[usize::from(g[6])]
            | B64_3[usize::from(g[7])];
        let v2 = B64_0[usize::from(g[8])]
            | B64_1[usize::from(g[9])]
            | B64_2[usize::from(g[10])]
            | B64_3[usize::from(g[11])];
        let v3 = B64_0[usize::from(g[12])]
            | B64_1[usize::from(g[13])]
            | B64_2[usize::from(g[14])]
            | B64_3[usize::from(g[15])];
        if (v0 | v1 | v2 | v3) >= BASE64_ERROR {
            return None;
        }
        dst[0..4].copy_from_slice(&v0.to_le_bytes());
        dst[3..7].copy_from_slice(&v1.to_le_bytes());
        dst[6..10].copy_from_slice(&v2.to_le_bytes());
        dst[9..12].copy_from_slice(&v3.to_le_bytes()[..3]);
    }
    let (chunks, remainder) = tail.as_chunks::<4>();
    let (dst_chunks, _) = dst_tail.as_chunks_mut::<3>();
    let mut bad = 0u32;
    for (chunk, dst) in chunks.iter().zip(dst_chunks) {
        let v = B64_0[usize::from(chunk[0])]
            | B64_1[usize::from(chunk[1])]
            | B64_2[usize::from(chunk[2])]
            | B64_3[usize::from(chunk[3])];
        bad |= v;
        dst.copy_from_slice(&v.to_le_bytes()[..3]);
    }
    if bad >= BASE64_ERROR {
        return None;
    }
    let (end, count) = decode_base64_tail(remainder)?;
    out[body_len..].copy_from_slice(&end[..count]);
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
    let has_percent =
        if raw.len() >= 64 { crate::scan::find_byte(raw, 0, b'%').is_some() } else { raw.contains(&b'%') };
    if !has_percent {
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

#[cfg(test)]
mod tests {
    use super::*;

    fn reference_decode_base64_clean(clean: &[u8]) -> Option<Vec<u8>> {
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

    fn encode_base64(input: &[u8], pad: bool) -> Vec<u8> {
        const ALPH: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut out = Vec::with_capacity(input.len().div_ceil(3) * 4);
        let chunks = input.chunks_exact(3);
        let rem = chunks.remainder();
        for c in chunks {
            let n = (u32::from(c[0]) << 16) | (u32::from(c[1]) << 8) | u32::from(c[2]);
            out.push(ALPH[((n >> 18) & 63) as usize]);
            out.push(ALPH[((n >> 12) & 63) as usize]);
            out.push(ALPH[((n >> 6) & 63) as usize]);
            out.push(ALPH[(n & 63) as usize]);
        }
        match rem {
            [a] => {
                let n = u32::from(*a) << 16;
                out.push(ALPH[((n >> 18) & 63) as usize]);
                out.push(ALPH[((n >> 12) & 63) as usize]);
                if pad {
                    out.extend_from_slice(b"==");
                }
            }
            [a, b] => {
                let n = (u32::from(*a) << 16) | (u32::from(*b) << 8);
                out.push(ALPH[((n >> 18) & 63) as usize]);
                out.push(ALPH[((n >> 12) & 63) as usize]);
                out.push(ALPH[((n >> 6) & 63) as usize]);
                if pad {
                    out.push(b'=');
                }
            }
            _ => {}
        }
        out
    }

    #[test]
    fn fast_base64_matches_reference_across_lengths_and_invalid_positions() {
        for len in 0..=40 {
            let raw: Vec<u8> = (0..len).map(|i| (i * 37 + 11) as u8).collect();
            let encoded = encode_base64(&raw, false);
            let actual = decode_base64_clean(&encoded);
            assert_eq!(actual, reference_decode_base64_clean(&encoded), "len={len}");
            assert_eq!(actual.as_deref(), Some(raw.as_slice()), "roundtrip len={len}");
            for pos in 0..encoded.len() {
                for bad in [b' ', b'\n', b'=', b'-', b'_', 0u8, 128u8, 255u8] {
                    let mut broken = encoded.clone();
                    broken[pos] = bad;
                    assert_eq!(
                        decode_base64_clean(&broken),
                        reference_decode_base64_clean(&broken),
                        "len={len} pos={pos} bad={bad}"
                    );
                }
            }
        }
        assert_eq!(decode_base64_clean(b"A"), None);
        assert_eq!(decode_base64_clean(b"AAAAA"), None);
        assert_eq!(decode_base64_clean(&[b'A'; 17]), None);
    }

    #[test]
    fn data_uri_handles_whitespace_padding_percent_and_large_payloads() {
        let raw: Vec<u8> = (0..50_000).map(|i| ((i * 131 + 7) & 0xff) as u8).collect();
        let encoded = encode_base64(&raw, true);
        let mut uri = b"data:image/png;base64,".to_vec();
        uri.extend_from_slice(&encoded);
        assert_eq!(decode_data_uri(&uri).as_deref(), Some(raw.as_slice()));

        let mut wrapped = b"DATA: image/png; BASE64 ,".to_vec();
        for line in encoded.chunks(76) {
            wrapped.extend_from_slice(line);
            wrapped.extend_from_slice(b"\r\n");
        }
        assert_eq!(decode_data_uri(&wrapped).as_deref(), Some(raw.as_slice()));

        assert_eq!(decode_data_uri(b"data:image/png;base64,"), Some(Vec::new()));
        assert_eq!(decode_data_uri(b"data:,hello%20world"), Some(b"hello world".to_vec()));
        assert_eq!(decode_data_uri(b"data:,plain"), Some(b"plain".to_vec()));
        assert_eq!(decode_data_uri(b"data:image/png;base64,AB%3D%3D"), Some(vec![0]));
        assert_eq!(decode_data_uri(b"data:no-comma"), None);
    }
}
