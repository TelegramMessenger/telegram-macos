use telegram_album_grid::{Options, Size, batches, grid};

pub fn case(line: &str) -> (Vec<Size>, Options) {
    let mut words = line.split_whitespace();
    let mut next = || f64::from_bits(u64::from_str_radix(words.next().unwrap(), 16).unwrap());
    let max_size = Size { width: next(), height: next() };
    let spacing = next();
    let min_width = next();
    let preview = next() != 0.0;
    let scale = next();
    let count = next() as usize;
    let sizes = (0..count).map(|_| Size { width: next(), height: next() }).collect();
    (sizes, Options { max_size, spacing, min_width, preview, scale })
}

pub fn answer(sizes: &[Size], options: Options) -> String {
    let result = grid(sizes, options);
    let mut values = vec![result.size.width, result.size.height];
    for cell in &result.cells {
        let image = cell.image_frame();
        values.extend([cell.aspect_ratio, f64::from(cell.corners)]);
        for frame in [cell.frame, image] {
            values.extend([frame.x, frame.y, frame.width, frame.height]);
        }
    }
    for range in batches(sizes.len(), |a, b| sizes[a].width <= sizes[b].width) {
        values.extend([range.start as f64, range.end as f64]);
    }
    let words: Vec<_> =
        values.iter().map(|v| format!("{:x}", if v.is_nan() { u64::MAX } else { v.to_bits() })).collect();
    words.join(" ")
}
