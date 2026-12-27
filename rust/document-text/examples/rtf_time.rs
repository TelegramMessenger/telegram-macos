use std::hint::black_box;
use std::time::Instant;
use telegram_document_text::rtf;

fn main() {
    let russian = br"\'c2\'f1\'f2\'f0\'e5\'f7\'e0 \'e2 \'f7\'e5\'f2\'e2\'e5\'f0\'e3 \'e2 17:30. ";
    let raw = b"\xc2\xf1\xf2\xf0\xe5\xf7\xe0 \xe2 \xf7\xe5\xf2\xe2\xe5\xf0\xe3 \xe2 17:30. ";
    let greek = br"\'c1\'e8\'de\'ed\'e1 \'ea\'e1\'e9 \'e5\'eb\'eb\'e7\'ed\'e9\'ea\'dc. ";
    let french = br"Caf\'e9 d\'e9j\'e0 pr\'eat. ";
    let cases: [(&str, i32, &[u8], usize); 12] = [
        ("empty", 1252, b"", 0),
        ("empty document", 1252, b"", 1),
        ("short", 1251, br"Hello \'ef\'f0\'e8\'e2\'e5\'f2", 1),
        ("four repeats", 1251, russian, 4),
        ("Russian", 1251, russian, 14_000),
        ("raw", 1251, raw, 14_000),
        ("French", 1252, french, 24_000),
        ("Greek", 1253, greek, 18_000),
        ("English", 1252, b"The train leaves from platform five at six. ", 8_500),
        ("Japanese", 932, br"\'93\'fa\'96\'7b ", 65_000),
        ("Unicode", 1251, br"\u1087?\u1088?\u1080?\u1074?\u1077?\u1090? ", 42_000),
        ("over limit", 1251, br"\'e1", 400_001),
    ];
    for (name, page, part, repeats) in cases {
        let mut input = Vec::new();
        if repeats > 0 {
            input.extend(format!(r"{{\rtf1\ansi\ansicpg{page} ").bytes());
            input.extend(part.repeat(repeats));
            input.push(b'}');
        }
        let read = || rtf::read(black_box(&input), true, |_| false);
        assert_eq!(read().is_none(), matches!(name, "empty" | "over limit"));
        let count = if input.is_empty() {
            2_000_000
        } else if input.len() < 2000 {
            10_000
        } else {
            3
        };
        let mut times = [0.0; 15];
        for time in &mut times {
            let start = Instant::now();
            for _ in 0..count {
                drop(black_box(read()));
            }
            *time = start.elapsed().as_secs_f64() * 1e3 / f64::from(count);
        }
        times.sort_by(f64::total_cmp);
        println!("{name}, {} bytes, {:.6} ms ({:.6} to {:.6})", input.len(), times[7], times[0], times[14]);
    }
}
