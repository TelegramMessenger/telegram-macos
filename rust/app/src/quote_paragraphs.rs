#![forbid(unsafe_code)]
use telegram_text_runs::blocks::{Mark, prepared_paragraphs};

pub fn map(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() % 8 != 0 {
        return false;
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

#[cfg(test)]
mod tests {
    use super::*;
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
