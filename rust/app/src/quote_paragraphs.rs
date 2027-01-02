#![forbid(unsafe_code)]
use telegram_text_runs::blocks::{Mark, prepared_paragraphs};

pub fn map(operation: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() % 8 != 0 {
        return false;
    }
    if operation == 1 {
        return highlight(input, output).is_some();
    }
    let input = input.chunks_exact(8).map(|w| i64::from_ne_bytes(w.try_into().unwrap())).collect::<Vec<_>>();
    let [l, q, e, c, data @ ..] = &input[..] else {
        return false;
    };
    let Some((l, q, e, c)) = usize::try_from(*l)
        .ok()
        .zip(usize::try_from(*q).ok())
        .zip(usize::try_from(*e).ok())
        .zip(usize::try_from(*c).ok())
        .map(|(((l, q), e), c)| (l, q, e, c))
    else {
        return false;
    };
    let Some(q2) = q.checked_mul(2) else {
        return false;
    };
    let Some(e2) = e.checked_mul(2) else {
        return false;
    };
    let Some(c2) = c.checked_mul(2) else {
        return false;
    };
    let Some((units, data)) = data.split_at_checked(l) else {
        return false;
    };
    let Some((blocks, data)) = data.split_at_checked(q2) else {
        return false;
    };
    let Some((entities, syntax)) = data.split_at_checked(e2) else {
        return false;
    };
    if syntax.len() != c2 {
        return false;
    }
    let Some(units) = units.iter().map(|&u| u16::try_from(u).ok()).collect::<Option<Vec<_>>>() else {
        return false;
    };
    let mut last = 0;
    let Some(blocks) = blocks
        .chunks_exact(2)
        .map(|r| {
            let start = usize::try_from(r[0]).ok()?;
            let end = usize::try_from(r[1]).ok()?;
            if start < last || start >= end || end > l {
                return None;
            }
            last = end;
            Some(start..end)
        })
        .collect::<Option<Vec<_>>>()
    else {
        return false;
    };
    let marks = |values: &[i64]| {
        values.chunks_exact(2).enumerate().map(|(i, r)| Mark { source: Some(i), range: r[0]..r[1] }).collect::<Vec<_>>()
    };
    if output.len() < 32 {
        return false;
    }
    let Some((units, entities, syntax)) = prepared_paragraphs(&units, &blocks, marks(entities), marks(syntax)) else {
        output[..32].fill(0);
        return true;
    };
    let Some(needed) = units
        .len()
        .checked_add(4)
        .and_then(|n| n.checked_add(entities.len().checked_mul(3)?))
        .and_then(|n| n.checked_add(syntax.len().checked_mul(3)?))
        .and_then(|n| n.checked_mul(8))
    else {
        return false;
    };
    if output.len() < needed {
        return false;
    }
    let mut words = output[..needed].chunks_exact_mut(8);
    let mut write = |v: i64| words.next().unwrap().copy_from_slice(&v.to_ne_bytes());
    write(1);
    write(units.len() as i64);
    write(entities.len() as i64);
    write(syntax.len() as i64);
    for unit in units {
        write(i64::from(unit));
    }
    for mark in entities.into_iter().chain(syntax) {
        write(mark.source.unwrap() as i64);
        write(mark.range.start);
        write(mark.range.end);
    }
    true
}

fn highlight(input: &[u8], output: &mut [u8]) -> Option<()> {
    let mut words = input.as_chunks::<8>().0.iter().map(|word| i64::from_ne_bytes(*word));
    let offset = words.next()?;
    let block_count = usize::try_from(words.next()?).ok()?;
    let (mut start, mut length) = (words.next()?, words.next()?);
    let (next, next_length) = (words.next()?, words.next()?);
    if next >= 0 && (start < 0 || next.abs_diff(offset) <= start.abs_diff(offset)) {
        (start, length) = (next, next_length);
    }
    if start < 0 || length <= 0 || output.len() != block_count.checked_add(1)?.checked_mul(16)? {
        return None;
    }
    let mut end = start.checked_add(length)?;
    let substitutions = words.len().checked_sub(block_count.checked_mul(3)?)?;
    if substitutions % 3 != 0 {
        return None;
    }
    let mut cursor = 0;
    for _ in 0..substitutions / 3 {
        let at = words.next()?;
        let shown = words.next()?;
        let original = words.next()?;
        if at < cursor || shown < 0 || original < 0 {
            return None;
        }
        cursor = at.checked_add(shown)?;
        let after = at.checked_add(original)?;
        let project = |position: i64, inside| {
            if position >= after {
                cursor.checked_add(position - after)
            } else if position > at {
                Some(inside)
            } else {
                Some(position)
            }
        };
        start = project(start, at)?;
        end = project(end, cursor)?;
    }
    let mut result = output.as_chunks_mut::<8>().0.iter_mut();
    let mut write = |value: i64| {
        result.next()?.copy_from_slice(&value.to_ne_bytes());
        Some(())
    };
    write(start)?;
    write(end - start)?;
    for _ in 0..block_count {
        let at = words.next()?;
        let size = words.next()?;
        let visible = words.next()?;
        if at < 0 || size < 0 || visible < 0 {
            return None;
        }
        let lower = start.max(at) - at;
        let upper = (end - at).min(size);
        if lower < upper && upper <= visible {
            write(lower)?;
            write(upper - lower)?;
        } else {
            write(0)?;
            write(0)?;
        }
    }
    Some(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spans(words: &[i64], blocks: usize) -> Option<Vec<i64>> {
        let input = words.iter().copied().flat_map(i64::to_ne_bytes).collect::<Vec<_>>();
        let mut output = vec![0; (blocks + 1) * 16];
        map(1, &input, &mut output).then(|| {
            output.as_chunks::<8>().0.iter().map(|word| i64::from_ne_bytes(*word)).collect()
        })
    }

    #[test]
    fn highlight_prefers_later_tie_and_intersects_visible_blocks() {
        let mut words = [4, 3, 2, 7, 6, 7, 0, 8, 8, 9, 2, 2, 11, 5, 1];
        assert_eq!(spans(&words, 3).unwrap(), [6, 7, 6, 2, 0, 2, 0, 0]);
        words[0] = 3;
        assert_eq!(spans(&words, 3).unwrap(), [2, 7, 2, 6, 0, 0, 0, 0]);
        words[0] = i64::MIN;
        assert_eq!(spans(&words, 3).unwrap()[0], 2);
    }

    #[test]
    fn highlight_expands_partial_emoji_and_accounts_for_prior_replacements() {
        let mut words = [5, 1, -1, 0, 5, 1, 0, 1, 2, 3, 1, 4, 0, 8, 8];
        assert_eq!(spans(&words, 1).unwrap(), [3, 1, 3, 1]);
        words[4] = 8;
        assert_eq!(spans(&words, 1).unwrap(), [4, 1, 4, 1]);
        words[4] = 1;
        words[5] = 7;
        assert_eq!(spans(&words, 1).unwrap(), [0, 4, 0, 4]);
    }

    #[test]
    fn highlight_rejects_overflow_overlaps_and_mismatched_buffers() {
        assert!(spans(&[0, 0, -1, 0, i64::MAX, 1], 0).is_none());
        assert!(spans(&[0, 0, -1, 0, 1, 2, 0, 3, 2, 2, 1, 2], 0).is_none());
        assert!(spans(&[0, 1, -1, 0, 1, 2], 1).is_none());
        assert!(spans(&[0, 0, -1, 0, 1, 2], 1).is_none());
        assert!(spans(&[0, 0, -1, 0, 1, 2, 0], 0).is_none());
    }

    #[test]
    fn wire_replaces_boundary_newlines_and_maps_original_objects() {
        let input = [5i64, 1, 2, 1, 97, 10, 120, 10, 98, 1, 4, 1, 4, 0, 5, 2, 3]
            .into_iter()
            .flat_map(i64::to_ne_bytes)
            .collect::<Vec<_>>();
        let mut output = [0u8; 144];
        assert!(map(0, &input, &mut output));
        let words = output.chunks_exact(8).map(|w| i64::from_ne_bytes(w.try_into().unwrap())).collect::<Vec<_>>();
        assert_eq!(&words[..18], &[1, 5, 2, 1, 97, 10, 120, 10, 98, 0, 2, 3, 1, 0, 5, 0, 2, 3]);
        assert!(!map(0, &input, &mut output[..143]));
        assert!(!map(0, &input[..input.len() - 1], &mut output));
        let bad = [2i64, 1, 0, 0, 97, 98, 0, 3].into_iter().flat_map(i64::to_ne_bytes).collect::<Vec<_>>();
        assert!(!map(0, &bad, &mut output));
        let no_edit = [3i64, 1, 0, 0, 97, 98, 99, 0, 3].into_iter().flat_map(i64::to_ne_bytes).collect::<Vec<_>>();
        assert!(map(0, &no_edit, &mut output[..32]));
        assert_eq!(&output[..32], &[0; 32]);
    }
}
