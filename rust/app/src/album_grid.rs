use loom_bridge::border;
use telegram_album_grid::{Options, Size, grid};

border! {
    fill telegram_album_grid = layout;
}

pub fn layout(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (words, []) = input.as_chunks::<8>() else {
        return false;
    };
    let (places, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    let Some((head, sizes)) = words.split_first_chunk::<6>() else {
        return false;
    };
    let (sizes, []) = sizes.as_chunks::<2>() else {
        return false;
    };
    if places.len() != 2 + sizes.len() * 5 {
        return false;
    }
    let [width, height, spacing, min_width, preview, scale] = head.map(f64::from_ne_bytes);
    let sizes: Vec<Size> = sizes
        .iter()
        .map(|&[width, height]| Size {
            width: f64::from_ne_bytes(width),
            height: f64::from_ne_bytes(height),
        })
        .collect();
    let max_size = Size { width, height };
    let result = grid(
        &sizes,
        Options {
            max_size,
            spacing,
            min_width,
            preview: preview != 0.0,
            scale,
        },
    );
    let word = |value: f64| (value + 0.0).to_ne_bytes();
    places[0] = word(result.size.width);
    places[1] = word(result.size.height);
    for (place, cell) in places[2..]
        .as_chunks_mut::<5>()
        .0
        .iter_mut()
        .zip(&result.cells)
    {
        let frame = cell.frame;
        *place = [
            frame.x,
            frame.y,
            frame.width,
            frame.height,
            f64::from(cell.corners),
        ]
        .map(word);
    }
    true
}

#[cfg(test)]
mod tests {
    use super::layout;

    fn words(values: &[f64]) -> Vec<u8> {
        values
            .iter()
            .flat_map(|value| value.to_ne_bytes())
            .collect()
    }

    #[test]
    fn two_squares_stand_side_by_side_and_bad_buffers_are_refused() {
        let input = words(&[302.0, 300.0, 2.0, 0.0, 0.0, 2.0, 100.0, 100.0, 100.0, 100.0]);
        let mut output = vec![0; 12 * 8];
        assert!(layout(0, &input, &mut output));
        assert_eq!(
            output,
            words(&[
                302.0, 150.0, 0.0, 0.0, 150.0, 150.0, 5.0, 152.0, 0.0, 150.0, 150.0, 10.0
            ])
        );
        assert!(!layout(0, &input, &mut output[8..]));
        assert!(!layout(0, &input[8..], &mut output));
        assert!(!layout(0, &input[..5 * 8], &mut output));
    }
}
