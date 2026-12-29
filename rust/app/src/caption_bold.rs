#![forbid(unsafe_code)]
use telegram_text_runs::bold::marked_pieces;

pub fn map(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() % 8 != 0 {
        return false;
    }
    let words = input.chunks_exact(8).map(|w| i64::from_ne_bytes(w.try_into().unwrap())).collect::<Vec<_>>();
    let [s, m, r, rest @ ..] = &words[..] else {
        return false;
    };
    let Some((s, m, r)) = usize::try_from(*s)
        .ok()
        .zip(usize::try_from(*m).ok())
        .zip(usize::try_from(*r).ok())
        .map(|((s, m), r)| (s, m, r))
    else {
        return false;
    };
    let Some(mc) = m.checked_mul(2) else {
        return false;
    };
    let Some(rc) = r.checked_mul(2) else {
        return false;
    };
    let Some((spans, rest)) = rest.split_at_checked(s) else {
        return false;
    };
    let Some((markers, ranges)) = rest.split_at_checked(mc) else {
        return false;
    };
    if ranges.len() != rc {
        return false;
    }
    let Some(spans) = spans.iter().map(|&x| usize::try_from(x).ok()).collect::<Option<Vec<_>>>() else {
        return false;
    };
    let Some(markers) = markers
        .chunks_exact(2)
        .map(|x| Some((usize::try_from(x[0]).ok()?, usize::try_from(x[1]).ok()?)))
        .collect::<Option<Vec<_>>>()
    else {
        return false;
    };
    let ranges = ranges.chunks_exact(2).map(|x| x[0]..x[1]).collect::<Vec<_>>();
    let Some((pieces, ranges)) = marked_pieces(&spans, &markers, &ranges) else {
        return false;
    };
    let Some(needed) = pieces
        .len()
        .checked_mul(4)
        .and_then(|n| n.checked_add(2))
        .and_then(|n| n.checked_add(ranges.len().checked_mul(3)?))
        .and_then(|n| n.checked_mul(8))
    else {
        return false;
    };
    if output.len() < needed {
        return false;
    }
    let mut out = output[..needed].chunks_exact_mut(8);
    let mut write = |v: i64| out.next().unwrap().copy_from_slice(&v.to_ne_bytes());
    write(pieces.len() as i64);
    write(ranges.len() as i64);
    for (span, lo, hi, bold) in pieces {
        write(span as i64);
        write(lo as i64);
        write(hi as i64);
        write(i64::from(bold));
    }
    for mark in ranges {
        write(mark.source as i64);
        write(mark.range.start);
        write(mark.range.end);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn native_markers_cross_span_edges_and_move_formats() {
        let words = [4i64, 3, 4, 2, 3, 0, 4, 1, 3, 4, 6, 7, 9, 0, 1, 1, 3, -3, 2, 4, 900];
        let input = words.into_iter().flat_map(i64::to_ne_bytes).collect::<Vec<_>>();
        let mut output = [0u8; 184];
        assert!(map(0, &input, &mut output));
        let out = output.chunks_exact(8).map(|w| i64::from_ne_bytes(w.try_into().unwrap())).collect::<Vec<_>>();
        assert_eq!(&out[..2], &[3, 3]);
        assert_eq!(&out[2..14], &[0, 0, 1, 0, 1, 3, 4, 1, 3, 6, 7, 0]);
        assert_eq!(&out[14..23], &[0, 0, 1, 2, -3, 1, 3, 2, 894]);
        assert!(!map(0, &input, &mut output[..183]));
        assert!(!map(0, &input[..input.len() - 1], &mut output));
        let bad = [1i64, 2, 0, 8, 1, 4, 3, 5].into_iter().flat_map(i64::to_ne_bytes).collect::<Vec<_>>();
        assert!(!map(0, &bad, &mut output));
    }
}
