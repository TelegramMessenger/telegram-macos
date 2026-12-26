fn picture(width: usize, height: usize, alpha: impl FnMut((usize, usize)) -> u8) -> (usize, usize, Vec<u8>) {
    (width, height, (0..height).flat_map(|y| (0..width).map(move |x| (x, y))).map(alpha).collect())
}

fn shape(edge: impl Fn(f64, f64) -> f64) -> (usize, usize, Vec<u8>) {
    let middle = |pixel: usize| pixel as f64 + 0.5 - 48.0;
    picture(96, 96, |(x, y)| (255.0 * edge(middle(x), middle(y)).clamp(0.0, 1.0)) as u8)
}

pub fn glyph(name: &str) -> (usize, usize, Vec<u8>) {
    let mut state = 7_u64;
    match name {
        "circle" => shape(|x, y| 40.0 - (x * x + y * y).sqrt() + 0.5),
        "star" => shape(|x, y| 44.5 - (x.abs() + y.abs()) - (x.abs() * y.abs()).sqrt() * 0.8),
        "half" => picture(96, 96, |(_, y)| if y < 48 { 255 } else { 0 }),
        "empty" => picture(96, 96, |_| 0),
        "solid" => picture(96, 96, |_| 255),
        "tiny" => picture(1, 1, |_| 255),
        "dot" => picture(96, 96, |(x, y)| if x == 95 && y == 95 { 200 } else { 0 }),
        "wide" => picture(61, 7, |(x, y)| (x * 37 + y * 91) as u8),
        "tall" => picture(5, 130, |(x, y)| (x * 53 + y * 29) as u8),
        "noise" => picture(96, 96, |_| {
            state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
            let mixed = (state ^ state >> 30).wrapping_mul(0xbf58_476d_1ce4_e5b9);
            let mixed = (mixed ^ mixed >> 27).wrapping_mul(0x94d0_49bb_1331_11eb);
            (mixed ^ mixed >> 31) as u8
        }),
        _ => panic!("{name}"),
    }
}
