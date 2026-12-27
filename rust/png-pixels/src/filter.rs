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
        let mut corner = [0u8; N];
        for (pixel, up) in pixels.iter_mut().zip(previous.as_chunks::<N>().0) {
            for i in 0..N {
                let predictor = if kind == 3 { left[i].midpoint(up[i]) } else { paeth(left[i], up[i], corner[i]) };
                pixel[i] = pixel[i].wrapping_add(predictor);
            }
            left = *pixel;
            corner = *up;
        }
    }
}

fn paeth(left: u8, up: u8, corner: u8) -> u8 {
    let x = i16::from(up) - i16::from(corner);
    let y = i16::from(left) - i16::from(corner);
    let z = (x + y).abs();
    if x.abs() <= y.abs() && x.abs() <= z {
        left
    } else if y.abs() <= z {
        up
    } else {
        corner
    }
}
