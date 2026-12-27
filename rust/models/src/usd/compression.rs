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
        } else {
            for offset in 0..matched {
                let byte = output[from + offset];
                output.push(byte);
            }
        }
    }
    Ok(())
}

const fn body_bytes() -> [u8; 256] {
    let mut table = [0u8; 256];
    let mut byte = 0;
    while byte < 256 {
        let mut total = 0;
        let mut slot = 0;
        while slot < 4 {
            total += match (byte >> (slot * 2)) & 3 {
                0 => 0,
                1 => 1,
                2 => 2,
                _ => 4,
            };
            slot += 1;
        }
        table[byte] = total as u8;
        byte += 1;
    }
    table
}

static BODY_BYTES: [u8; 256] = body_bytes();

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
    let mut needed: usize = codes[..full].iter().map(|&byte| usize::from(BODY_BYTES[usize::from(byte)])).sum();
    if rest > 0 {
        needed += usize::from(BODY_BYTES[usize::from(codes[full] & ((1u16 << (rest * 2)) - 1) as u8)]);
    }
    if body.len() < needed {
        return Err(Error::Malformed);
    }
    let mut padded = Vec::with_capacity(needed + 4);
    padded.extend_from_slice(&body[..needed]);
    padded.extend_from_slice(&[0; 4]);
    let mut result = Vec::with_capacity(count);
    let mut previous = 0i32;
    let delta = |code: u8, at: usize| -> i32 {
        let raw = u64::from(u32::from_le_bytes([padded[at], padded[at + 1], padded[at + 2], padded[at + 3]]));
        let shift = 64 - 8 * usize::from(CODE_WIDTH[usize::from(code)]).max(1);
        if code == 0 { common } else { ((raw << shift) as i64 >> shift) as i32 }
    };
    let mut base = 0usize;
    for &byte in &codes[..full] {
        let codes4 = [byte & 3, (byte >> 2) & 3, (byte >> 4) & 3, byte >> 6];
        let first = base;
        let second = first + usize::from(CODE_WIDTH[usize::from(codes4[0])]);
        let third = second + usize::from(CODE_WIDTH[usize::from(codes4[1])]);
        let fourth = third + usize::from(CODE_WIDTH[usize::from(codes4[2])]);
        base = fourth + usize::from(CODE_WIDTH[usize::from(codes4[3])]);
        for (code, at) in codes4.into_iter().zip([first, second, third, fourth]) {
            previous = previous.wrapping_add(delta(code, at));
            result.push(previous);
        }
    }
    for slot in 0..rest {
        let code = (codes[full] >> (slot * 2)) & 3;
        previous = previous.wrapping_add(delta(code, base));
        base += usize::from(CODE_WIDTH[usize::from(code)]);
        result.push(previous);
    }
    Ok(result)
}

static CODE_WIDTH: [u8; 4] = [0, 1, 2, 4];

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
    let mut result = Vec::with_capacity(count.min(encoded.len().saturating_mul(4)));
    let mut previous = 0i64;
    for index in 0..count {
        let code = (codes[index >> 2] >> ((index & 3) * 2)) & 3;
        let delta = match code {
            0 => common,
            1 => signed(&mut header, 2)?,
            2 => signed(&mut header, 4)?,
            _ => signed(&mut header, 8)?,
        };
        previous = previous.wrapping_add(delta);
        result.push(previous);
    }
    Ok(result)
}

fn signed(cursor: &mut Cursor, width: usize) -> Result<i64, Error> {
    let raw = cursor.unsigned(width)?;
    let shift = 64 - width * 8;
    Ok(((raw << shift) as i64) >> shift)
}
