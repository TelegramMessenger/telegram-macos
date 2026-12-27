use telegram_sticker_colors::key_paths::{KeyPathColor, paint_key_paths};

fn bytes(word: &str) -> Vec<u8> {
    (1..word.len()).step_by(2).map(|i| u8::from_str_radix(&word[i..i + 2], 16).unwrap()).collect()
}

pub struct Case {
    json: Vec<u8>,
    colors: Vec<(String, [f64; 3])>,
}

pub fn case(line: &str) -> Case {
    let mut words = line.split(' ');
    let json = bytes(words.next().unwrap());
    let count: usize = words.next().unwrap().parse().unwrap();
    let colors = (0..count)
        .map(|_| {
            let path = String::from_utf8(bytes(words.next().unwrap())).unwrap();
            let rgb = [0; 3].map(|_| f64::from_bits(u64::from_str_radix(words.next().unwrap(), 16).unwrap()));
            (path, rgb)
        })
        .collect();
    Case { json, colors }
}

pub fn run(case: &Case) -> Option<Vec<u8>> {
    let colors: Vec<_> = case.colors.iter().map(|(path, rgb)| KeyPathColor { key_path: path, rgb: *rgb }).collect();
    paint_key_paths(&case.json, &colors)
}

/// `h` and the bytes in hexadecimal, or `refused`.
pub fn answer(case: &Case) -> String {
    match run(case) {
        None => "refused".to_string(),
        Some(out) => std::iter::once("h".to_string()).chain(out.iter().map(|b| format!("{b:02x}"))).collect(),
    }
}
