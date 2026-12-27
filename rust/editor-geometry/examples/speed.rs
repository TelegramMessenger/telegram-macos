use std::hint::black_box;
use std::time::Instant;
use telegram_editor_geometry::{Alignment, ButtonRow, Fit, Style};

fn main() {
    let row = ButtonRow { height: 30.0, spacing: 6.0, limit: 3, padding: 12.0, minimum_padding: 4.0 };
    let cases = [
        ("3 buttons, justified", 3, Alignment::Justify),
        ("8 buttons, left", 8, Alignment::Left),
        ("100 buttons, centred", 100, Alignment::Center),
    ];
    for (name, count, alignment) in cases {
        let calls = 200_000 / count;
        let mut best = f64::MAX;
        for _ in 0..9 {
            let start = Instant::now();
            for call in 0..calls {
                black_box(row.pack(
                    black_box(count),
                    alignment,
                    (300 + call % 7) as f64,
                    false,
                    |index| Style { is_link: index % 5 == 0, badge_reserve: if index % 3 == 0 { 8.0 } else { 0.0 } },
                    |index, available, inset| {
                        let wanted = (40 + index * 37 % 160) as f64 + inset + inset;
                        let width = if wanted < available { wanted } else { available };
                        Fit { attachment: index, width, truncated: wanted > available }
                    },
                ));
            }
            best = best.min(start.elapsed().as_secs_f64() * 1e9 / calls as f64);
        }
        println!("{name} | rust {best:.1} ns");
    }
}
