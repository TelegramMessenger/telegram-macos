use telegram_text_runs::bold::bold;

pub fn map(range_count: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(prefix) = usize::try_from(range_count).ok().and_then(|n| n.checked_mul(16)) else { return false; };
    let Some((ranges, text)) = input.split_at_checked(prefix) else { return false; };
    let Ok(text) = std::str::from_utf8(text) else { return false; };
    let length = text.encode_utf16().count();
    let Some(ranges) = ranges.chunks_exact(16).map(|record| {
        let lo = i64::from_le_bytes(record[..8].try_into().ok()?);
        let hi = i64::from_le_bytes(record[8..].try_into().ok()?);
        if lo < 0 || hi < lo || usize::try_from(hi).ok()? > length { return None; }
        Some(lo..hi)
    }).collect::<Option<Vec<_>>>() else { return false; };
    let Some(plan) = bold(text, &[length], &ranges) else { return false; };
    let Some(needed) = plan.pieces.len().checked_mul(4).and_then(|n| n.checked_add(2))
        .and_then(|n| n.checked_add(plan.ranges.len().checked_mul(3)?))
        .and_then(|n| n.checked_mul(8)) else { return false; };
    if output.len() < needed { return false; }
    let mut words = output[..needed].chunks_exact_mut(8);
    let mut write = |v: i64| words.next().unwrap().copy_from_slice(&v.to_ne_bytes());
    write(plan.pieces.len() as i64); write(plan.ranges.len() as i64);
    for piece in plan.pieces {
        write(piece.source as i64); write(piece.lower as i64); write(piece.upper as i64); write(i64::from(piece.bold));
    }
    for mark in plan.ranges {
        write(mark.source as i64); write(mark.range.start); write(mark.range.end);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::map;
    #[test]
    fn wire_plans_bold_and_links() {
        let text = "**a**b**c";
        let mut input = [0i64, 5, 5, 6, 6, 9].into_iter().flat_map(i64::to_le_bytes).collect::<Vec<_>>();
        input.extend(text.as_bytes());
        let mut output = [0u8; 184];
        assert!(map(3, &input, &mut output));
        let words = output.chunks_exact(8).map(|w| i64::from_ne_bytes(w.try_into().unwrap())).collect::<Vec<_>>();
        assert_eq!(&words[..2], &[3, 3]);
        assert_eq!(&words[2..14], &[2,0,1,1, 5,1,2,0, 8,2,3,0]);
        assert_eq!(&words[14..23], &[0,0,1, 1,1,2, 2,2,3]);
        assert!(!map(3, &input, &mut output[..183]));
        assert!(!map(4, &input, &mut output));
        assert!(!map(0, &[255], &mut output));
    }
}
