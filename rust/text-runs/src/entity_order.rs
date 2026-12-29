#![forbid(unsafe_code)]

pub fn order(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (records, []) = input.as_chunks::<40>() else {
        return false;
    };
    if records.len().checked_mul(8) != Some(output.len()) {
        return false;
    }
    let mut keys = records
        .iter()
        .enumerate()
        .map(|(i, r)| {
            let (words, []) = r.as_chunks::<8>() else { unreachable!() };
            let [a, b, c, d, e] = words else { unreachable!() };
            let (weight, p0, p1, lower, upper) = (
                i64::from_ne_bytes(*a),
                i64::from_ne_bytes(*b),
                i64::from_ne_bytes(*c),
                i64::from_ne_bytes(*d),
                i64::from_ne_bytes(*e),
            );
            (weight, p0, p1, lower, upper, i)
        })
        .collect::<Vec<_>>();
    keys.sort_unstable();
    for (record, key) in output.chunks_exact_mut(8).zip(keys) {
        record.copy_from_slice(&(key.5 as i64).to_ne_bytes());
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn stable_numeric_order_preserves_ties_and_native_rank() {
        let data = [
            [6i64, 0, 0, 0, 4],
            [10, 2, 0, 0, 4],
            [10, 1, 0, 2, 4],
            [6, 0, 0, -1, 4],
            [6, 0, 0, 0, 4],
            [10, 1, 0, 1, 4],
        ];
        let input = data.into_iter().flatten().flat_map(i64::to_ne_bytes).collect::<Vec<_>>();
        let mut output = [0u8; 48];
        assert!(order(0, &input, &mut output));
        let words = output.chunks_exact(8).map(|w| i64::from_ne_bytes(w.try_into().unwrap())).collect::<Vec<_>>();
        assert_eq!(words, [3, 0, 4, 5, 2, 1]);
        assert!(!order(0, &input[..input.len() - 1], &mut output));
        assert!(!order(0, &input, &mut output[..47]));
        assert!(order(0, &[], &mut []));
    }
}
