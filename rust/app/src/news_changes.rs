use loom_bridge::border;
use telegram_news_changes::{Identity, Row, changes};

const MAX_ROWS: usize = 1 << 20;

border! {
    fill telegram_news_changes = run;
}

fn read_word(words: &[[u8; 8]], cursor: &mut usize) -> Option<u64> {
    let word = *words.get(*cursor)?;
    *cursor += 1;
    Some(u64::from_ne_bytes(word))
}

fn read_rows(words: &[[u8; 8]], cursor: &mut usize, count: usize) -> Option<Vec<Row>> {
    let mut rows = Vec::with_capacity(count);
    for _ in 0..count {
        let head = read_word(words, cursor)?;
        let peer = read_word(words, cursor)? as i64;
        let extra = read_word(words, cursor)?;
        let tag = head & 0xFF;
        let feedback = match head >> 8 {
            0 => false,
            1 => true,
            _ => return None,
        };
        let identity = match tag {
            0 => Identity::Post {
                peer,
                namespace: extra as u32 as i32,
                id: (extra >> 32) as u32 as i32,
            },
            1 => Identity::Album {
                peer,
                key: extra as i64,
            },
            2 => Identity::Interests,
            3 => Identity::Loading,
            4 => Identity::Empty,
            _ => return None,
        };
        rows.push(Row { identity, feedback });
    }
    Some(rows)
}

pub fn run(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (in_words, []) = input.as_chunks::<8>() else {
        return false;
    };
    let (out_words, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    let mut cursor = 0;
    let (Some(left_raw), Some(right_raw), Some(preserves_raw)) = (
        read_word(in_words, &mut cursor),
        read_word(in_words, &mut cursor),
        read_word(in_words, &mut cursor),
    ) else {
        return false;
    };
    if preserves_raw > 1 {
        return false;
    }
    let (Ok(left_count), Ok(right_count)) = (usize::try_from(left_raw), usize::try_from(right_raw))
    else {
        return false;
    };
    let Some(total_rows) = left_count.checked_add(right_count) else {
        return false;
    };
    if left_count > MAX_ROWS || right_count > MAX_ROWS {
        return false;
    }
    let Some(expected_words) = total_rows.checked_mul(3).and_then(|n| n.checked_add(3)) else {
        return false;
    };
    if in_words.len() != expected_words {
        return false;
    }
    let Some(left) = read_rows(in_words, &mut cursor, left_count) else {
        return false;
    };
    let Some(right) = read_rows(in_words, &mut cursor, right_count) else {
        return false;
    };
    let result = changes(&left, &right, preserves_raw != 0);
    let Some(needed) = 4usize
        .checked_add(result.deleted.len())
        .and_then(|n| n.checked_add(result.inserted.len()))
        .and_then(|n| n.checked_add(result.retained.len().checked_mul(2)?))
    else {
        return false;
    };
    if out_words.len() < needed {
        return false;
    }
    let mut out = 0;
    let mut push = |value: u64| {
        out_words[out] = value.to_ne_bytes();
        out += 1;
    };
    push(result.deleted.len() as u64);
    push(result.inserted.len() as u64);
    push(result.retained.len() as u64);
    push(u64::from(result.save_visible));
    for index in result.deleted {
        push(index as u64);
    }
    for index in result.inserted {
        push(index as u64);
    }
    for (old, new) in result.retained {
        push(old as u64);
        push(new as u64);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    fn word(bytes: &[u8], index: usize) -> u64 {
        u64::from_ne_bytes(bytes[index * 8..(index + 1) * 8].try_into().unwrap())
    }

    #[test]
    fn changes_round_trip_and_refuses_bad_input() {
        let input = pack(&[
            2,
            3,
            1,
            0,
            42,
            (1u64 << 32),
            1,
            42,
            9,
            2,
            0,
            0,
            0,
            42,
            (1u64 << 32),
            1,
            42,
            9,
        ]);
        let mut out = vec![0u8; (4 + 2 + 3 + 4) * 8];
        assert!(run(0, &input, &mut out));
        assert_eq!(word(&out, 0), 0);
        assert_eq!(word(&out, 1), 1);
        assert_eq!(word(&out, 2), 2);
        assert_eq!(word(&out, 3), 1);
        assert_eq!(word(&out, 4), 0);
        assert_eq!(word(&out, 5), 0);
        assert_eq!(word(&out, 6), 1);
        assert_eq!(word(&out, 7), 1);
        assert_eq!(word(&out, 8), 2);
        assert!(!run(0, &[1, 2], &mut out));
        assert!(!run(0, &input, &mut out[..16]));
    }
}
