mod glyphs;

use std::str::SplitWhitespace;

use telegram_gift_background::{Backdrop, Background, COLOR_STOPS, Ellipse, Glyph, Gradient, Pattern, Rect, Style};

fn numbers<const N: usize>(words: &mut SplitWhitespace) -> [f64; N] {
    std::array::from_fn(|_| words.next().unwrap().parse().unwrap())
}

fn color(words: &mut SplitWhitespace) -> [f64; 3] {
    let value = u32::from_str_radix(words.next().unwrap(), 16).unwrap();
    [value >> 16, value >> 8 & 255, value & 255].map(|channel| f64::from(channel) / 255.0)
}

fn convert(name: &str, [red, green, blue]: [f64; 3]) -> [f64; 3] {
    match name {
        "same" => [red, green, blue],
        "swap" => [blue, red, green],
        "square" => [red * red, green * green, blue * blue],
        _ => panic!("{name}"),
    }
}

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3))
}

fn area(words: &mut SplitWhitespace) -> (Ellipse, Rect) {
    let [center_x, center_y, radius_x, radius_y, x, y, width, height] = numbers(words);
    (Ellipse { center: [center_x, center_y], radii: [radius_x, radius_y] }, Rect { x, y, width, height })
}

fn colors(from: [f64; 3], to: [f64; 3], conversion: &str) -> [[f64; 3]; COLOR_STOPS] {
    std::array::from_fn(|stop| {
        let part = stop as f64 / (COLOR_STOPS - 1) as f64;
        convert(conversion, std::array::from_fn(|channel| from[channel] + (to[channel] - from[channel]) * part))
    })
}

fn answer(line: &str) -> (String, String) {
    let (input, expected) = line.split_once(" result ").unwrap();
    let mut words = input.split_whitespace();
    let (_, conversion) = (words.next(), words.next().unwrap());
    let [width, height, scale, corner_radius] = numbers(&mut words);
    let mut background = Background { width, height, scale, corner_radius, fill: None, gradient: None, pattern: None };
    let (mut alpha, mut frames, mut pattern) = (Vec::new(), Vec::new(), None);
    while let Some(part) = words.next() {
        match part {
            "fill" => background.fill = Some(convert(conversion, color(&mut words))),
            "gradient" => {
                let (ellipse, clip) = area(&mut words);
                let (from, to) = (color(&mut words), color(&mut words));
                background.gradient = Some(Gradient { ellipse, clip, colors: colors(from, to, conversion) });
            }
            "pattern" => {
                let (width, height, values) = glyphs::glyph(words.next().unwrap());
                let (ellipse, clip) = area(&mut words);
                let color = convert(conversion, color(&mut words));
                let [color_alpha, glyph_alpha] = numbers(&mut words);
                alpha = values;
                pattern = Some((ellipse, clip, color, color_alpha, glyph_alpha, width, height));
            }
            "frames" => {
                while words.clone().next().is_some() {
                    let [x, y, width, height] = numbers(&mut words);
                    frames.push(Rect { x, y, width, height });
                }
            }
            _ => panic!("{part}"),
        }
    }
    background.pattern = pattern.map(|(ellipse, clip, color, color_alpha, glyph_alpha, width, height)| Pattern {
        ellipse,
        clip,
        color,
        color_alpha,
        glyph: Glyph { width, height, alpha: &alpha },
        glyph_alpha,
        frames: &frames,
    });
    let answer = background
        .render()
        .map_or("none".into(), |pixels| format!("{} {} {} {}", pixels.width, pixels.height, pixels.bytes_per_row, hash(&pixels.bgra)));
    (answer, expected.into())
}

#[test]
fn every_picture_has_the_bytes_of_swift() {
    let lines = include_str!("swift.txt").lines();
    let wrong: Vec<&str> = lines
        .filter(|line| {
            let (answer, expected) = answer(line);
            answer != expected
        })
        .collect();
    assert!(wrong.is_empty(), "{wrong:#?}");
}

fn style(words: &mut SplitWhitespace) -> Style {
    match words.next().unwrap() {
        "i" => {
            let [gift_center_y, corner_radius] = numbers(words);
            Style::Item { gift_center_y, corner_radius }
        }
        "m" => {
            let [pattern_center_y, corner_radius] = numbers(words);
            Style::Message { pattern_center_y, corner_radius }
        }
        "h" => {
            let [pattern_center_y] = numbers(words);
            Style::Header { pattern_center_y }
        }
        "p" => {
            let [x, y, avatar_size, default_height, gradient_x, gradient_y] = numbers(words);
            Style::Profile { avatar_center: [x, y], avatar_size, default_height, gradient_center: [gradient_x, gradient_y] }
        }
        kind => panic!("{kind}"),
    }
}

fn styled(line: &str) -> (String, String) {
    let (input, expected) = line.split_once(" result ").unwrap();
    let mut words = input.split_whitespace();
    let (_, conversion, mode) = (words.next(), words.next().unwrap(), words.next().unwrap());
    let [width, height, scale] = numbers(&mut words);
    let style = style(&mut words);
    assert_eq!(words.next(), Some("colors"));
    let [center, edge, pattern] = std::array::from_fn(|_| color(&mut words));
    assert_eq!(words.next(), Some("glyph"));
    let glyph = Some(words.next().unwrap()).filter(|name| *name != "none" && mode != "placeholder").map(glyphs::glyph);
    let backdrop = Backdrop {
        style,
        width,
        height,
        scale,
        fill: (mode != "pattern").then(|| convert(conversion, edge)),
        gradient: (mode == "full").then(|| colors(center, edge, conversion)),
        pattern: glyph
            .as_ref()
            .map(|(width, height, alpha)| (convert(conversion, pattern), Glyph { width: *width, height: *height, alpha })),
    };
    let size: Vec<usize> = expected.split_whitespace().skip(1).take(2).map(|word| word.parse().unwrap()).collect();
    let mut bgra = vec![0; size.iter().product::<usize>() * usize::from(!size.is_empty())];
    let answer = backdrop
        .render_into(&mut bgra)
        .map_or("none".into(), |(width, height, bytes_per_row)| format!("{width} {height} {bytes_per_row} {}", hash(&bgra)));
    (answer, expected.into())
}

#[test]
fn every_style_has_the_bytes_of_swift() {
    let wrong: Vec<&str> = include_str!("styles.txt")
        .lines()
        .filter(|line| {
            let (answer, expected) = styled(line);
            answer != expected
        })
        .collect();
    assert!(wrong.is_empty(), "{wrong:#?}");
}
