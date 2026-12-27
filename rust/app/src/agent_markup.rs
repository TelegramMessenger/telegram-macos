use std::ops::Range;
use std::str;
use telegram_agent_markup::{decode as decode_markup, encode as encode_markup};

fn read_u64(bytes: &[u8]) -> Option<u64> {
    Some(u64::from_le_bytes(bytes.get(..8)?.try_into().ok()?))
}

fn write_u64(dst: &mut [u8], value: u64) {
    dst.copy_from_slice(&value.to_le_bytes());
}

pub fn encode(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(count) = read_u64(input).and_then(|v| usize::try_from(v).ok()) else {
        return false;
    };
    let Some(ranges_bytes) = count.checked_mul(16) else {
        return false;
    };
    let Some(text_start) = ranges_bytes.checked_add(8) else {
        return false;
    };
    let Some(range_data) = input.get(8..text_start) else {
        return false;
    };
    let Ok(text) = str::from_utf8(&input[text_start..]) else {
        return false;
    };
    let mut ranges = Vec::with_capacity(count);
    for chunk in range_data.chunks_exact(16) {
        let Some(start) = read_u64(&chunk[0..8]).and_then(|v| usize::try_from(v).ok()) else {
            return false;
        };
        let Some(end) = read_u64(&chunk[8..16]).and_then(|v| usize::try_from(v).ok()) else {
            return false;
        };
        ranges.push(Range { start, end });
    }
    let Some(encoded) = encode_markup(text, &ranges) else {
        return false;
    };
    let bytes = encoded.as_bytes();
    let Some(needed) = bytes.len().checked_add(8) else {
        return false;
    };
    if output.len() < needed {
        return false;
    }
    write_u64(&mut output[0..8], bytes.len() as u64);
    output[8..needed].copy_from_slice(bytes);
    true
}

pub fn decode(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(count) = read_u64(input).and_then(|v| usize::try_from(v).ok()) else {
        return false;
    };
    let Ok(marked) = str::from_utf8(&input[8..]) else {
        return false;
    };
    let Some((text, ranges)) = decode_markup(marked, count) else {
        return false;
    };
    let bytes = text.as_bytes();
    let Some(ranges_bytes) = ranges.len().checked_mul(16) else {
        return false;
    };
    let Some(text_offset) = ranges_bytes.checked_add(8) else {
        return false;
    };
    let Some(needed) = text_offset.checked_add(bytes.len()) else {
        return false;
    };
    if output.len() < needed {
        return false;
    }
    write_u64(&mut output[0..8], bytes.len() as u64);
    for (i, range) in ranges.iter().enumerate() {
        let base = 8 + i * 16;
        write_u64(&mut output[base..base + 8], range.start as u64);
        write_u64(&mut output[base + 8..base + 16], range.end as u64);
    }
    output[text_offset..needed].copy_from_slice(bytes);
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_and_refuses_malformed_inputs() {
        let mut req = Vec::new();
        req.extend_from_slice(&2u64.to_le_bytes());
        for v in [0u64, 5, 6, 11] {
            req.extend_from_slice(&v.to_le_bytes());
        }
        req.extend_from_slice(b"Hello world");
        let mut out = [0u8; 128];
        assert!(encode(0, &req, &mut out));
        let len = read_u64(&out).unwrap() as usize;
        assert_eq!(&out[8..8 + len], b"<f0>Hello</f0> <f1>world</f1>");

        let mut dreq = Vec::new();
        dreq.extend_from_slice(&2u64.to_le_bytes());
        dreq.extend_from_slice(&out[8..8 + len]);
        let mut dout = [0u8; 128];
        assert!(decode(0, &dreq, &mut dout));
        let dlen = read_u64(&dout).unwrap() as usize;
        assert_eq!(read_u64(&dout[8..16]), Some(0));
        assert_eq!(read_u64(&dout[16..24]), Some(5));
        assert_eq!(read_u64(&dout[24..32]), Some(6));
        assert_eq!(read_u64(&dout[32..40]), Some(11));
        assert_eq!(&dout[40..40 + dlen], b"Hello world");

        assert!(!encode(0, &req[..7], &mut out));
        assert!(!encode(0, &req, &mut out[..10]));
        assert!(!decode(0, &dreq[..7], &mut dout));
        assert!(!decode(0, &dreq, &mut dout[..10]));
    }
}
