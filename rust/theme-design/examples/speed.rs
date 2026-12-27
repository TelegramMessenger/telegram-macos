//! Median time of making one theme: the colours, the wallpaper and the text over a palette.

use std::hint::black_box;
use std::time::Instant;

use telegram_theme_design::{Base, Design, Theme, Tint};

fn main() {
    let names: Vec<String> = (0..600).map(|index| format!("color{index}")).collect();
    for (title, count, grays) in [("80 colours", 80, 4), ("600 colours", 600, 2), ("600 grays", 600, 1)] {
        let palette: Vec<_> = (0..count)
            .map(|index| {
                let level = f64::from(index % 200 + 20) / 255.0;
                let green = if index % grays == 0 { level } else { 1.0 - level };
                (names[index as usize].as_str(), Some([level, green, level, 1.0]))
            })
            .collect();
        let theme = Theme { accent: Some(0x00aaff), bubbles: &[], tint: Tint::Soft, colors: &[] };
        let base = Base { accent: 0, dark: false, classic: false, tinted: false };
        let mut times: Vec<f64> = (0..9)
            .map(|_| {
                let start = Instant::now();
                for _ in 0..20 {
                    let design = Design::new(black_box(theme), base);
                    black_box((design.wallpaper(), design.text("", black_box(&palette))));
                }
                start.elapsed().as_secs_f64() * 1e6 / 20.0
            })
            .collect();
        times.sort_by(f64::total_cmp);
        let design = Design::new(theme, base);
        println!("{title} {:.1} us {} bytes {:x?}", times[4], design.text("", &palette).len(), design.wallpaper());
    }
}
