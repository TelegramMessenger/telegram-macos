use std::{fs, hint::black_box, time::Instant};
use telegram_windows_clipboard::*;

fn measure(name: &str, times: usize, mut call: impl FnMut() -> usize) {
    let mut samples = [0.; 7];
    let expected = call();
    for sample in &mut samples {
        let now = Instant::now();
        for _ in 0..times {
            assert_eq!(call(), expected);
        }
        *sample = now.elapsed().as_secs_f64() * 1000. / times as f64;
    }
    samples.sort_by(f64::total_cmp);
    println!("{name} {expected} {} {} {}", samples[0], samples[3], samples[6]);
}

fn main() {
    let read = |name| fs::read_to_string(name).unwrap();
    let paths: Vec<_> = read("fileset").lines().map(|line| format!("C:\\{}", line.replace('/', "\\"))).collect();
    let drop = encode_files(paths.iter().map(String::as_str)).unwrap();
    let page = read("page");
    let text = read("text");
    let large = read("large");
    let wide = encode_unicode(&text);
    assert_eq!(decode_files(&drop), paths);
    assert_eq!(decode_unicode(&wide).unwrap(), text);
    assert_eq!(decode_html(&encode_html(&page)), Some(page.as_str()));
    measure("text", 1, || black_box(encode_unicode(black_box(&text))).len());
    measure("large", 1, || black_box(encode_unicode(black_box(&large))).len());
    measure("read", 1, || black_box(decode_unicode(black_box(&wide)).unwrap()).len());
    measure("ansi", 1, || black_box(decode_ansi(black_box(text.as_bytes())).unwrap().into_owned()).len());
    measure("html", 100, || black_box(encode_html(black_box(&page))).len());
    measure("files", 1, || {
        let paths = decode_files(black_box(&drop));
        let flat = black_box(paths.join("\0"));
        black_box(flat.split('\0').map(str::to_owned).collect::<Vec<_>>()).len()
    });
    measure("tiny", 10000, || black_box(encode_unicode(black_box("Hi 🙂"))).len());
}
