use crate::replacements::Mark;
use std::ops::Range;

pub fn marked_pieces(
    spans: &[usize],
    markers: &[(usize, usize)],
    ranges: &[Range<i64>],
) -> Option<(Vec<(usize, usize, usize, bool)>, Vec<Mark>)> {
    let length = spans.iter().try_fold(0usize, |n, &s| n.checked_add(s))?;
    i64::try_from(length).ok()?;
    let mut previous = 0;
    let mut removed = vec![0i64];
    for &(lo, hi) in markers {
        if lo < previous || hi <= lo || hi > length {
            return None;
        }
        previous = hi;
        removed.push(removed.last()?.checked_add(i64::try_from(hi - lo).ok()?)?);
    }
    let moved = |pos: i64| {
        let n = markers.partition_point(|&(_, end)| i64::try_from(end).is_ok_and(|end| end <= pos));
        let part = markers.get(n).map_or(0, |&(lo, _)| pos.saturating_sub(lo as i64).max(0));
        pos - removed[n] - part
    };
    let ranges = ranges
        .iter()
        .enumerate()
        .filter_map(|(source, r)| {
            let range = moved(r.start)..moved(r.end);
            (range.start < range.end).then_some(Mark { source, range })
        })
        .collect();
    let mut pieces = Vec::new();
    let (mut at, mut m) = (0, 0);
    for (span, &size) in spans.iter().enumerate() {
        let end = at + size;
        while at < end {
            while markers.get(m).is_some_and(|&(_, hi)| hi <= at) {
                m += 1;
            }
            match markers.get(m) {
                Some(&(lo, hi)) if lo <= at => at = hi.min(end),
                _ => {
                    let upper = markers.get(m).map_or(end, |&(lo, _)| lo.min(end));
                    pieces.push((span, at, upper, m % 2 == 1 && m < markers.len()));
                    at = upper;
                }
            }
        }
    }
    Some((pieces, ranges))
}
