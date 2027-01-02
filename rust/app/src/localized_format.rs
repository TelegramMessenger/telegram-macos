use telegram_localized_format::format;

fn read_u32(bytes: &[u8], cursor: &mut usize) -> Option<usize> {
    let end = cursor.checked_add(4)?;
    let slice: [u8; 4] = bytes.get(*cursor..end)?.try_into().ok()?;
    *cursor = end;
    Some(u32::from_le_bytes(slice) as usize)
}

fn read_str<'a>(bytes: &'a [u8], cursor: &mut usize, len: usize) -> Option<&'a str> {
    let end = cursor.checked_add(len)?;
    let slice = bytes.get(*cursor..end)?;
    *cursor = end;
    std::str::from_utf8(slice).ok()
}

pub(crate) fn run(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if id == 1 {
        if output.len() < 4 {
            return false;
        }
        let Ok(template) = std::str::from_utf8(input) else {
            return false;
        };
        let count = format(template, &[]).inserted.len() as u32;
        output[0..4].copy_from_slice(&count.to_le_bytes());
        return true;
    }
    if id != 0 || output.len() < 16 {
        return false;
    }
    let mut cursor = 0;
    let (Some(format_len), Some(wanted_len), Some(arg_count)) = (
        read_u32(input, &mut cursor),
        read_u32(input, &mut cursor),
        read_u32(input, &mut cursor),
    ) else {
        return false;
    };
    let Some(template) = read_str(input, &mut cursor, format_len) else {
        return false;
    };
    let Some(wanted) = read_str(input, &mut cursor, wanted_len) else {
        return false;
    };
    let mut stack = [""; 8];
    let mut heap = Vec::new();
    let args: &[&str] = if arg_count <= stack.len() {
        for slot in &mut stack[..arg_count] {
            let Some(len) = read_u32(input, &mut cursor) else {
                return false;
            };
            let Some(value) = read_str(input, &mut cursor, len) else {
                return false;
            };
            *slot = value;
        }
        &stack[..arg_count]
    } else {
        if arg_count > (input.len() - cursor) / 4 {
            return false;
        }
        heap.reserve(arg_count);
        for _ in 0..arg_count {
            let Some(len) = read_u32(input, &mut cursor) else {
                return false;
            };
            let Some(value) = read_str(input, &mut cursor, len) else {
                return false;
            };
            heap.push(value);
        }
        &heap
    };
    if cursor != input.len() {
        return false;
    }
    let formatted = format(template, args);
    let text = formatted.text.as_bytes();
    output[0..4].copy_from_slice(&(text.len() as u32).to_le_bytes());
    if wanted_len > 0
        && let Some(range) = formatted.range_of(args, wanted)
    {
        output[4..8].copy_from_slice(&1u32.to_le_bytes());
        output[8..12].copy_from_slice(&(range.start as u32).to_le_bytes());
        output[12..16].copy_from_slice(&(range.len() as u32).to_le_bytes());
    }
    if 16 + text.len() <= output.len() {
        output[16..16 + text.len()].copy_from_slice(text);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack(template: &str, wanted: &str, args: &[&str]) -> Vec<u8> {
        let mut buf = Vec::new();
        buf.extend_from_slice(&(template.len() as u32).to_le_bytes());
        buf.extend_from_slice(&(wanted.len() as u32).to_le_bytes());
        buf.extend_from_slice(&(args.len() as u32).to_le_bytes());
        buf.extend_from_slice(template.as_bytes());
        buf.extend_from_slice(wanted.as_bytes());
        for arg in args {
            buf.extend_from_slice(&(arg.len() as u32).to_le_bytes());
            buf.extend_from_slice(arg.as_bytes());
        }
        buf
    }

    #[test]
    fn formats_captures_counts_and_refuses_malformed() {
        let input = pack("👋 %2$@, %1$@", "Zoë", &["Ann", "Zoë"]);
        let mut out = vec![0u8; 64];
        assert!(run(0, &input, &mut out));
        let len = u32::from_le_bytes(out[0..4].try_into().unwrap()) as usize;
        assert_eq!(&out[16..16 + len], "👋 Zoë, Ann".as_bytes());
        assert_eq!(u32::from_le_bytes(out[4..8].try_into().unwrap()), 1);
        assert_eq!(u32::from_le_bytes(out[8..12].try_into().unwrap()), 3);
        assert_eq!(u32::from_le_bytes(out[12..16].try_into().unwrap()), 3);

        let mut small = vec![0u8; 16];
        assert!(run(0, &input, &mut small));
        assert_eq!(u32::from_le_bytes(small[0..4].try_into().unwrap()) as usize, len);

        let mut count_out = [0u8; 4];
        assert!(run(1, "%1$@ and %2$d".as_bytes(), &mut count_out));
        assert_eq!(u32::from_le_bytes(count_out), 2);
        assert!(!run(2, b"", &mut out));
        assert!(!run(0, b"\x01", &mut out));
    }

    #[test]
    fn refuses_arg_count_exceeding_remaining_input_without_reserving() {
        let mut input = Vec::new();
        input.extend_from_slice(&0u32.to_le_bytes());
        input.extend_from_slice(&0u32.to_le_bytes());
        input.extend_from_slice(&u32::MAX.to_le_bytes());
        let mut out = [0u8; 16];
        assert!(!run(0, &input, &mut out));
    }
}
