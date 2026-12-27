use std::hint::black_box;
use std::time::Instant;
use telegram_qr_writer::{Code, Correction};

fn measure(kind: &str, part: &str, length: usize, level: Correction, size: usize) {
    let input: String = part.chars().cycle().take(length).collect();
    let code = || Code::new(black_box(&input), level);
    assert_eq!(code().map_or(0, |code| code.size()), size);
    let run = |count: usize| {
        let start = Instant::now();
        (0..count).for_each(|_| drop(black_box(code())));
        start.elapsed().as_nanos() as f64
    };
    let mut count = 1;
    while run(count) < 3e6 {
        count *= 2;
    }
    let mut samples = [(); 5].map(|_| run(count) / count as f64 / 1000.0);
    samples.sort_by(f64::total_cmp);
    let result = if size == 0 { "refused".to_string() } else { size.to_string() };
    println!("{kind} {length} {level:?} {result}: least {:.2} us, median {:.2} us", samples[0], samples[2]);
}

fn main() {
    use Correction::{High, Low, Medium, Quartile};

    let link = "https://t.me/telegram?start=abcdefghij_klmnopqrstuvwxyz&text=";
    let digits = "0123456789";
    let mixed = "https://t.me/addlist/Zq_x-7?a=b&c=d0123456789012345678HTTPS://T.ME/A";
    for (kind, part, length, sizes) in [
        ("link", link, 20, [25, 25, 25, 29]),
        ("link", link, 200, [53, 57, 65, 77]),
        ("link", link, 2000, [149, 169, 0, 0]),
        ("digits", digits, 2000, [97, 109, 129, 145]),
    ] {
        for (level, size) in [Low, Medium, Quartile, High].into_iter().zip(sizes) {
            measure(kind, part, length, level, size);
        }
    }
    measure("mixed", mixed, 1200, High, 165);
    measure("link", link, 2953, Low, 177);
    measure("link", link, 1273, High, 177);
    measure("digits", digits, 7089, Low, 177);
}
