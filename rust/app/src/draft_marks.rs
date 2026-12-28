use telegram_draft_edits::typing_in_code as check_typing_in_code;
use telegram_draft_marks::{Kind, Mark, Priority, normalize as normalize_marks};

fn kind(code: i64) -> Option<Kind> {
    Some(match code {
        0 => Kind::Bold,
        1 => Kind::Italic,
        2 => Kind::Pre,
        3 => Kind::Code,
        4 => Kind::Strike,
        5 => Kind::Mention,
        6 => Kind::Url,
        7 => Kind::Spoiler,
        8 => Kind::Underline,
        9 => Kind::Animated,
        10 => Kind::Date,
        11 => Kind::Quote,
        12 => Kind::AnalyticsExcluded,
        _ => return None,
    })
}

fn kind_code(kind: Kind) -> i64 {
    match kind {
        Kind::Bold => 0,
        Kind::Italic => 1,
        Kind::Pre => 2,
        Kind::Code => 3,
        Kind::Strike => 4,
        Kind::Mention => 5,
        Kind::Url => 6,
        Kind::Spoiler => 7,
        Kind::Underline => 8,
        Kind::Animated => 9,
        Kind::Date => 10,
        Kind::Quote => 11,
        Kind::AnalyticsExcluded => 12,
    }
}

fn read_i64(bytes: &[u8]) -> i64 {
    let chunk: [u8; 8] = bytes.try_into().unwrap();
    i64::from_le_bytes(chunk)
}

fn write_i64(out: &mut [u8], value: i64) {
    out.copy_from_slice(&value.to_le_bytes());
}

fn run_normalize(input: &[u8], output: &mut [u8]) -> Option<()> {
    if input.len() < 16 || (input.len() - 16) % 32 != 0 || output.len() < 8 {
        return None;
    }
    let len = usize::try_from(read_i64(&input[0..8])).ok()?;
    let priority = match read_i64(&input[8..16]) {
        0 => Priority::Input,
        1 => Priority::Start,
        _ => return None,
    };
    let count = (input.len() - 16) / 32;
    let mut marks = Vec::with_capacity(count);
    for chunk in input[16..].chunks_exact(32) {
        let k = kind(read_i64(&chunk[0..8]))?;
        let start = read_i64(&chunk[8..16]).clamp(isize::MIN as i64, isize::MAX as i64) as isize;
        let end = read_i64(&chunk[16..24]).clamp(isize::MIN as i64, isize::MAX as i64) as isize;
        let payload = usize::try_from(read_i64(&chunk[24..32])).ok()?;
        marks.push(Mark { kind: k, start, end, payload });
    }
    let normalized = normalize_marks(&marks, len, priority, |a, b| a == b);
    let needed = 8usize.checked_add(normalized.len().checked_mul(32)?)?;
    if output.len() < needed {
        return None;
    }
    write_i64(&mut output[0..8], normalized.len() as i64);
    for (i, mark) in normalized.iter().enumerate() {
        let base = 8 + i * 32;
        write_i64(&mut output[base..base + 8], kind_code(mark.kind));
        write_i64(&mut output[base + 8..base + 16], mark.start as i64);
        write_i64(&mut output[base + 16..base + 24], mark.end as i64);
        write_i64(&mut output[base + 24..base + 32], mark.payload as i64);
    }
    Some(())
}

pub fn normalize(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    run_normalize(input, output).is_some()
}

fn run_typing_in_code(id: u64, input: &[u8], output: &mut [u8]) -> Option<()> {
    if input.len() % 2 != 0 || output.is_empty() {
        return None;
    }
    let list_start = if id == 0 {
        None
    } else {
        Some(usize::try_from(id - 1).ok()?)
    };
    let mut units = Vec::with_capacity(input.len() / 2);
    for pair in input.chunks_exact(2) {
        units.push(u16::from_le_bytes([pair[0], pair[1]]));
    }
    let inside = check_typing_in_code(&units, list_start)?;
    output[0] = u8::from(inside);
    Some(())
}

pub fn typing_in_code(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    run_typing_in_code(id, input, output).is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack(words: &[i64]) -> Vec<u8> {
        let mut out = Vec::with_capacity(words.len() * 8);
        for &w in words {
            out.extend_from_slice(&w.to_le_bytes());
        }
        out
    }

    #[test]
    fn normalizes_and_checks_typing_in_code_and_refuses_malformed() {
        let req = pack(&[
            10, 0,
            2, 2, 6, 0,
            3, 0, 10, 0,
        ]);
        let mut out = vec![0u8; 8 + 32 * 6];
        assert!(normalize(0, &req, &mut out));
        assert_eq!(read_i64(&out[0..8]), 3);
        assert_eq!(read_i64(&out[8..16]), 2);
        assert_eq!(read_i64(&out[16..24]), 2);
        assert_eq!(read_i64(&out[24..32]), 6);
        assert_eq!(read_i64(&out[40..48]), 3);
        assert_eq!(read_i64(&out[48..56]), 0);
        assert_eq!(read_i64(&out[56..64]), 2);
        assert_eq!(read_i64(&out[72..80]), 3);
        assert_eq!(read_i64(&out[80..88]), 6);
        assert_eq!(read_i64(&out[88..96]), 10);
        assert!(!normalize(0, &req[..req.len() - 1], &mut out));
        assert!(!normalize(0, &req, &mut out[..8]));

        let mut u16_bytes = Vec::new();
        for u in "hello `code".encode_utf16() {
            u16_bytes.extend_from_slice(&u.to_le_bytes());
        }
        let mut flag = [0u8; 1];
        assert!(typing_in_code(0, &u16_bytes, &mut flag));
        assert_eq!(flag[0], 1);
        assert!(!typing_in_code(100, &u16_bytes, &mut flag));
        assert!(!typing_in_code(0, &u16_bytes[..u16_bytes.len() - 1], &mut flag));
    }
}
