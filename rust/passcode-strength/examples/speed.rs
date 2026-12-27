use std::hint::black_box;
use std::time::Instant;

fn main() {
    let long = "Tr0ub4dor&3 ".repeat(8);
    for text in [
        "1234",
        "123456",
        "qwerty123",
        "P@ssw0rd2024!",
        "correct horse battery staple",
        "xK9#mQ2$vL7!pR4&",
        "пароль1990привет",
        &long,
    ] {
        let mut times: Vec<f64> = (0..9)
            .map(|_| {
                let start = Instant::now();
                for _ in 0..200 {
                    black_box(telegram_passcode_strength::bits(black_box(text)));
                }
                start.elapsed().as_secs_f64() * 1e6 / 200.0
            })
            .collect();
        times.sort_by(f64::total_cmp);
        println!(
            "{} {:.3} us {} {}",
            text.chars().count(),
            times[4],
            telegram_passcode_strength::bits(text),
            telegram_passcode_strength::level(text)
        );
    }
}
