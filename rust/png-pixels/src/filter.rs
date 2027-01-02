pub fn undo(kind: u8, row: &mut [u8], previous: &[u8], distance: usize) -> Option<()> {
    match kind {
        0 => {}
        2 => {
            for (v, up) in row.iter_mut().zip(previous) {
                *v = v.wrapping_add(*up);
            }
        }
        1 | 3 | 4 => match distance {
            1 => reconstruct::<1>(kind, row, previous),
            2 => reconstruct::<2>(kind, row, previous),
            3 => reconstruct::<3>(kind, row, previous),
            4 => reconstruct::<4>(kind, row, previous),
            6 => reconstruct::<6>(kind, row, previous),
            8 => reconstruct::<8>(kind, row, previous),
            _ => return None,
        },
        _ => return None,
    }
    Some(())
}

fn reconstruct<const N: usize>(kind: u8, row: &mut [u8], previous: &[u8]) {
    let mut left = [0u8; N];
    let pixels = row.as_chunks_mut::<N>().0;
    if kind == 1 || previous.is_empty() {
        for pixel in pixels {
            for i in 0..N {
                let predictor = if kind == 3 { left[i] / 2 } else { left[i] };
                pixel[i] = pixel[i].wrapping_add(predictor);
            }
            left = *pixel;
        }
    } else {
        let rows = pixels.iter_mut().zip(previous.as_chunks::<N>().0);
        if kind == 3 {
            for (pixel, up) in rows {
                for i in 0..N {
                    let predictor = if N == 4 {
                        (left[i] & up[i]).wrapping_add((left[i] ^ up[i]) >> 1)
                    } else {
                        left[i].midpoint(up[i])
                    };
                    pixel[i] = pixel[i].wrapping_add(predictor);
                }
                left = *pixel;
            }
        } else {
            let mut corner = [0u8; N];
            for (pixel, &up) in rows {
                for i in 0..N {
                    left[i] = pixel[i].wrapping_add(paeth(left[i], up[i], corner[i]));
                }
                *pixel = left;
                corner = up;
            }
        }
    }
}

fn paeth(left: u8, up: u8, corner: u8) -> u8 {
    let threshold = i16::from(corner) * 3 - (i16::from(left) + i16::from(up));
    let (low, high) = (left.min(up), left.max(up));
    let near = if i16::from(high) <= threshold { low } else { corner };
    if threshold <= i16::from(low) { high } else { near }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn average_matches_midpoint_for_all_byte_pairs() {
        for a in 0..=255u8 {
            for b in 0..=255u8 {
                assert_eq!((a & b).wrapping_add((a ^ b) >> 1), a.midpoint(b));
            }
        }
        let mut seed = 0x5678_9abc_def0_1234u64;
        let mut next = || {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            (seed >> 56) as u8
        };
        for distance in [1usize, 2, 3, 4, 6, 8] {
            for len in [0usize, 1, 3, 4, 7, 8, 12, 16, 63, 64, 128] {
                let mut fast: Vec<u8> = (0..len).map(|_| next()).collect();
                let prev: Vec<u8> = (0..len).map(|_| next()).collect();
                let mut expected = fast.clone();
                assert_eq!(undo(3, &mut fast, &prev, distance), Some(()));
                let whole = (len / distance) * distance;
                for i in 0..whole {
                    let left = if i >= distance { expected[i - distance] } else { 0 };
                    expected[i] = expected[i].wrapping_add(left.midpoint(prev[i]));
                }
                assert_eq!(&fast[..whole], &expected[..whole], "distance {distance}, len {len}");
            }
        }
    }

    fn predicted(left: u8, up: u8, corner: u8) -> u8 {
        let estimate = i16::from(left) + i16::from(up) - i16::from(corner);
        let [to_left, to_up, to_corner] = [left, up, corner].map(|value| (estimate - i16::from(value)).abs());
        if to_left <= to_up && to_left <= to_corner {
            left
        } else if to_up <= to_corner {
            up
        } else {
            corner
        }
    }

    #[test]
    fn paeth_rows_are_undone_like_single_bytes() {
        for bytes in 0..1u32 << 24 {
            let [left, up, corner, _] = bytes.to_le_bytes();
            assert_eq!(paeth(left, up, corner), predicted(left, up, corner), "{left} {up} {corner}");
        }
        let mut seed = 4493u32;
        let mut next = || {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 24) as u8
        };
        for distance in [1usize, 2, 3, 4, 6, 8] {
            for pixels in 0..200 {
                let previous: Vec<u8> = (0..pixels * distance).map(|_| next()).collect();
                let mut row: Vec<u8> = previous.iter().map(|_| next()).collect();
                let mut expected = row.clone();
                for i in 0..expected.len() {
                    let at = i.checked_sub(distance);
                    let left = at.map_or(0, |at| expected[at]);
                    let corner = at.map_or(0, |at| previous[at]);
                    expected[i] = expected[i].wrapping_add(predicted(left, previous[i], corner));
                }
                if previous.is_empty() {
                    continue;
                }
                assert_eq!(undo(4, &mut row, &previous, distance), Some(()));
                assert_eq!(row, expected, "distance {distance}, pixels {pixels}");
            }
        }
    }
}
