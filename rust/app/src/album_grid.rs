use telegram_album_grid::{Cell, Frame, Options, Size, grid_into};

fn read_f64(bytes: &[u8], at: usize) -> f64 {
    f64::from_ne_bytes(bytes[at..at + 8].try_into().unwrap())
}

fn write_f64(bytes: &mut [u8], at: usize, value: f64) {
    bytes[at..at + 8].copy_from_slice(&(value + 0.0).to_ne_bytes());
}

fn layout(flags: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() < 40 || (input.len() - 40) % 16 != 0 {
        return false;
    }
    let count = (input.len() - 40) / 16;
    if output.len() != (2 + count * 6) * 8 {
        return false;
    }
    let options = Options {
        max_size: Size { width: read_f64(input, 0), height: read_f64(input, 8) },
        spacing: read_f64(input, 16),
        min_width: read_f64(input, 24),
        preview: flags != 0,
        scale: read_f64(input, 32),
    };
    let empty = Cell { aspect_ratio: 1.0, frame: Frame::default(), corners: 0 };
    let mut stack_in = [Size::default(); 16];
    let mut stack_out = [empty; 16];
    let mut heap_in = Vec::new();
    let mut heap_out = Vec::new();
    let (sizes, cells): (&mut [Size], &mut [Cell]) = if count <= 16 {
        (&mut stack_in[..count], &mut stack_out[..count])
    } else {
        heap_in.resize(count, Size::default());
        heap_out.resize(count, empty);
        (&mut heap_in, &mut heap_out)
    };
    for (index, slot) in sizes.iter_mut().enumerate() {
        let at = 40 + index * 16;
        *slot = Size { width: read_f64(input, at), height: read_f64(input, at + 8) };
    }
    let size = grid_into(sizes, options, cells);
    write_f64(output, 0, size.width);
    write_f64(output, 8, size.height);
    for (index, cell) in cells.iter().enumerate() {
        let at = (2 + index * 6) * 8;
        write_f64(output, at, cell.aspect_ratio);
        write_f64(output, at + 8, cell.frame.x);
        write_f64(output, at + 16, cell.frame.y);
        write_f64(output, at + 24, cell.frame.width);
        write_f64(output, at + 32, cell.frame.height);
        write_f64(output, at + 40, f64::from(cell.corners));
    }
    true
}

loom_bridge::border! {
    fill telegram_album_grid = layout;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn computes_album_grid_through_border() {
        let mut input = Vec::new();
        for value in [302.0f64, 300.0, 2.0, 0.0, 2.0, 100.0, 100.0, 100.0, 100.0] {
            input.extend_from_slice(&value.to_ne_bytes());
        }
        let mut output = vec![0u8; (2 + 2 * 6) * 8];
        assert!(layout(0, &input, &mut output));
        assert_eq!(read_f64(&output, 0), 302.0);
        assert_eq!(read_f64(&output, 8), 150.0);
        assert_eq!(read_f64(&output, 56), 5.0);
        assert_eq!(read_f64(&output, 104), 10.0);
        assert!(!layout(0, &input, &mut output[8..]));
        assert!(!layout(0, &input[8..], &mut output));
        assert!(!layout(0, &input[..32], &mut output));
    }
}
