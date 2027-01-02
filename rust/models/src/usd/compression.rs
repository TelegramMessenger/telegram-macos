use super::cursor::Cursor;
use crate::Error;

pub fn decompress(input: &[u8], maximum_size: usize) -> Result<Vec<u8>, Error> {
    let (&chunks, rest) = input.split_first().ok_or(Error::Malformed)?;
    let mut output = Vec::new();
    if chunks == 0 {
        block(rest, &mut output, maximum_size)?;
        return Ok(output);
    }
    let mut cursor = Cursor::new(rest, 0);
    for _ in 0..chunks {
        let size = cursor.u32()? as usize;
        let chunk = cursor.advance(size)?;
        block(chunk, &mut output, maximum_size)?;
    }
    Ok(output)
}

fn block(input: &[u8], output: &mut Vec<u8>, limit: usize) -> Result<(), Error> {
    let start = output.len();
    let mut index = 0;

    fn length(input: &[u8], index: &mut usize, initial: usize, limit: usize) -> Result<usize, Error> {
        let mut total = initial;
        if initial != 15 {
            return Ok(total);
        }
        loop {
            let byte = *input.get(*index).ok_or(Error::Malformed)?;
            *index += 1;
            total += usize::from(byte);
            if total > limit {
                return Err(Error::Malformed);
            }
            if byte != 255 {
                return Ok(total);
            }
        }
    }

    while index < input.len() {
        let token = input[index];
        index += 1;
        let literals = length(input, &mut index, usize::from(token >> 4), limit)?;
        if literals > input.len() - index || literals > limit - output.len() {
            return Err(Error::Malformed);
        }
        output.extend_from_slice(&input[index..index + literals]);
        index += literals;
        if index == input.len() {
            return Ok(());
        }
        if input.len() - index < 2 {
            return Err(Error::Malformed);
        }
        let distance = usize::from(input[index]) | usize::from(input[index + 1]) << 8;
        index += 2;
        let matched = length(input, &mut index, usize::from(token & 15), limit)? + 4;
        if distance == 0 || distance > output.len() - start || matched > limit - output.len() {
            return Err(Error::Malformed);
        }
        let from = output.len() - distance;
        if distance >= matched {
            output.extend_from_within(from..from + matched);
        } else if distance == 1 {
            let byte = output[from];
            output.resize(output.len() + matched, byte);
        } else {
            output.reserve(matched);
            let mut left = matched;
            while left > 0 {
                let step = left.min(output.len() - from);
                output.extend_from_within(from..from + step);
                left -= step;
            }
        }
    }
    Ok(())
}

const fn body_bytes(widths: [u8; 4]) -> [u8; 256] {
    let mut table = [0u8; 256];
    let mut byte = 0;
    while byte < 256 {
        let mut total = 0;
        let mut slot = 0;
        while slot < 4 {
            total += widths[(byte >> (slot * 2)) & 3];
            slot += 1;
        }
        table[byte] = total;
        byte += 1;
    }
    table
}

static BODY_BYTES_32: [u8; 256] = body_bytes([0, 1, 2, 4]);
static BODY_BYTES_64: [u8; 256] = body_bytes([0, 2, 4, 8]);

#[inline(always)]
fn read_delta32(code: u8, body: &[u8], base: &mut usize, common: i32) -> i32 {
    let at = *base;
    match code {
        0 => common,
        1 => {
            *base = at + 1;
            i32::from(body[at] as i8)
        }
        2 => {
            *base = at + 2;
            i32::from(i16::from_le_bytes([body[at], body[at + 1]]))
        }
        _ => {
            *base = at + 4;
            i32::from_le_bytes([body[at], body[at + 1], body[at + 2], body[at + 3]])
        }
    }
}

#[inline(always)]
fn read_delta64(code: u8, body: &[u8], base: &mut usize, common: i64) -> i64 {
    let at = *base;
    match code {
        0 => common,
        1 => {
            *base = at + 2;
            i64::from(i16::from_le_bytes([body[at], body[at + 1]]))
        }
        2 => {
            *base = at + 4;
            i64::from(i32::from_le_bytes([body[at], body[at + 1], body[at + 2], body[at + 3]]))
        }
        _ => {
            *base = at + 8;
            i64::from_le_bytes([
                body[at],
                body[at + 1],
                body[at + 2],
                body[at + 3],
                body[at + 4],
                body[at + 5],
                body[at + 6],
                body[at + 7],
            ])
        }
    }
}

pub fn integers32(input: &[u8], count: usize) -> Result<Vec<i32>, Error> {
    if count == 0 {
        return Ok(Vec::new());
    }
    let code_bytes = count.checked_mul(2).and_then(|n| n.checked_add(7)).ok_or(Error::Malformed)? / 8;
    let maximum = count.checked_mul(4).and_then(|n| n.checked_add(4 + code_bytes)).ok_or(Error::Malformed)?;
    let encoded = decompress(input, maximum)?;
    let mut header = Cursor::new(&encoded, 0);
    let common = signed(&mut header, 4)? as i32;
    let codes = header.advance(code_bytes)?;
    let body = &encoded[header.offset..];
    let (full, rest) = (count / 4, count % 4);
    let mut needed: usize = codes[..full].iter().map(|&byte| usize::from(BODY_BYTES_32[usize::from(byte)])).sum();
    if rest > 0 {
        needed += usize::from(BODY_BYTES_32[usize::from(codes[full] & ((1u16 << (rest * 2)) - 1) as u8)]);
    }
    let Some(body) = body.get(..needed) else {
        return Err(Error::Malformed);
    };
    let mut result = Vec::with_capacity(count);
    let mut previous = 0i32;
    let mut base = 0usize;
    for &byte in &codes[..full] {
        let [d0, d1, d2, d3] = match byte {
            0x00 => [common; 4],
            0x55 => {
                let raw = &body[base..base + 4];
                base += 4;
                [
                    i32::from(raw[0] as i8),
                    i32::from(raw[1] as i8),
                    i32::from(raw[2] as i8),
                    i32::from(raw[3] as i8),
                ]
            }
            0xaa => {
                let raw = &body[base..base + 8];
                base += 8;
                [
                    i32::from(i16::from_le_bytes([raw[0], raw[1]])),
                    i32::from(i16::from_le_bytes([raw[2], raw[3]])),
                    i32::from(i16::from_le_bytes([raw[4], raw[5]])),
                    i32::from(i16::from_le_bytes([raw[6], raw[7]])),
                ]
            }
            0xff => {
                let raw = &body[base..base + 16];
                base += 16;
                [
                    i32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]),
                    i32::from_le_bytes([raw[4], raw[5], raw[6], raw[7]]),
                    i32::from_le_bytes([raw[8], raw[9], raw[10], raw[11]]),
                    i32::from_le_bytes([raw[12], raw[13], raw[14], raw[15]]),
                ]
            }
            _ => [
                read_delta32(byte & 3, body, &mut base, common),
                read_delta32((byte >> 2) & 3, body, &mut base, common),
                read_delta32((byte >> 4) & 3, body, &mut base, common),
                read_delta32(byte >> 6, body, &mut base, common),
            ],
        };
        let v0 = previous.wrapping_add(d0);
        let v1 = v0.wrapping_add(d1);
        let v2 = v1.wrapping_add(d2);
        let v3 = v2.wrapping_add(d3);
        previous = v3;
        result.extend_from_slice(&[v0, v1, v2, v3]);
    }
    for slot in 0..rest {
        let code = (codes[full] >> (slot * 2)) & 3;
        previous = previous.wrapping_add(read_delta32(code, body, &mut base, common));
        result.push(previous);
    }
    Ok(result)
}

pub fn integers64(input: &[u8], count: usize) -> Result<Vec<i64>, Error> {
    if count == 0 {
        return Ok(Vec::new());
    }
    let code_bytes = count.checked_mul(2).and_then(|n| n.checked_add(7)).ok_or(Error::Malformed)? / 8;
    let maximum = count.checked_mul(8).and_then(|n| n.checked_add(8 + code_bytes)).ok_or(Error::Malformed)?;
    let encoded = decompress(input, maximum)?;
    let mut header = Cursor::new(&encoded, 0);
    let common = signed(&mut header, 8)?;
    let codes = header.advance(code_bytes)?;
    let body = &encoded[header.offset..];
    let (full, rest) = (count / 4, count % 4);
    let mut needed: usize = codes[..full].iter().map(|&byte| usize::from(BODY_BYTES_64[usize::from(byte)])).sum();
    if rest > 0 {
        needed += usize::from(BODY_BYTES_64[usize::from(codes[full] & ((1u16 << (rest * 2)) - 1) as u8)]);
    }
    let Some(body) = body.get(..needed) else {
        return Err(Error::Malformed);
    };
    let mut result = Vec::with_capacity(count);
    let mut previous = 0i64;
    let mut base = 0usize;
    for &byte in &codes[..full] {
        let [d0, d1, d2, d3] = match byte {
            0x00 => [common; 4],
            0x55 => {
                let raw = &body[base..base + 8];
                base += 8;
                [
                    i64::from(i16::from_le_bytes([raw[0], raw[1]])),
                    i64::from(i16::from_le_bytes([raw[2], raw[3]])),
                    i64::from(i16::from_le_bytes([raw[4], raw[5]])),
                    i64::from(i16::from_le_bytes([raw[6], raw[7]])),
                ]
            }
            0xaa => {
                let raw = &body[base..base + 16];
                base += 16;
                [
                    i64::from(i32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]])),
                    i64::from(i32::from_le_bytes([raw[4], raw[5], raw[6], raw[7]])),
                    i64::from(i32::from_le_bytes([raw[8], raw[9], raw[10], raw[11]])),
                    i64::from(i32::from_le_bytes([raw[12], raw[13], raw[14], raw[15]])),
                ]
            }
            0xff => {
                let raw = &body[base..base + 32];
                base += 32;
                [
                    i64::from_le_bytes([raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7]]),
                    i64::from_le_bytes([raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15]]),
                    i64::from_le_bytes([raw[16], raw[17], raw[18], raw[19], raw[20], raw[21], raw[22], raw[23]]),
                    i64::from_le_bytes([raw[24], raw[25], raw[26], raw[27], raw[28], raw[29], raw[30], raw[31]]),
                ]
            }
            _ => [
                read_delta64(byte & 3, body, &mut base, common),
                read_delta64((byte >> 2) & 3, body, &mut base, common),
                read_delta64((byte >> 4) & 3, body, &mut base, common),
                read_delta64(byte >> 6, body, &mut base, common),
            ],
        };
        let v0 = previous.wrapping_add(d0);
        let v1 = v0.wrapping_add(d1);
        let v2 = v1.wrapping_add(d2);
        let v3 = v2.wrapping_add(d3);
        previous = v3;
        result.extend_from_slice(&[v0, v1, v2, v3]);
    }
    for slot in 0..rest {
        let code = (codes[full] >> (slot * 2)) & 3;
        previous = previous.wrapping_add(read_delta64(code, body, &mut base, common));
        result.push(previous);
    }
    Ok(result)
}

fn signed(cursor: &mut Cursor, width: usize) -> Result<i64, Error> {
    let raw = cursor.unsigned(width)?;
    let shift = 64 - width * 8;
    Ok(((raw << shift) as i64) >> shift)
}
