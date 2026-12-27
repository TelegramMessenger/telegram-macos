use std::fmt::Write;
use telegram_editor_geometry::{Alignment, ButtonRow, Fit, Frame, Style, nearest_index};

pub fn answer(line: &str) -> String {
    let mut words = line.split_ascii_whitespace();
    let mut next = || words.next().expect("a word");
    let number = |word: &str| f64::from_bits(u64::from_str_radix(word, 16).expect("bits"));
    let whole = |word: &str| word.parse::<usize>().expect("a count");
    if next() == "n" {
        let count = whole(next());
        let (x, y) = (number(next()), number(next()));
        let frames: Vec<Frame> = (0..count)
            .map(|_| Frame { x: number(next()), y: number(next()), width: number(next()), height: number(next()) })
            .collect();
        let best = nearest_index(x, y, &frames).map_or(-1, |index| index as i64);
        return best.to_string();
    }
    let count = whole(next());
    let alignment = [Alignment::Justify, Alignment::Left, Alignment::Center, Alignment::Right][whole(next())];
    let is_rtl = whole(next()) == 1;
    let limit = whole(next());
    let width = number(next());
    let row = ButtonRow {
        height: number(next()),
        spacing: number(next()),
        limit,
        padding: number(next()),
        minimum_padding: number(next()),
    };
    let buttons: Vec<(bool, f64, f64)> =
        (0..count).map(|_| (whole(next()) == 1, number(next()), number(next()))).collect();
    let packed = row.pack(
        count,
        alignment,
        width,
        is_rtl,
        |index| Style { is_link: buttons[index].0, badge_reserve: buttons[index].1 },
        |index, available, inset| {
            let wanted = buttons[index].2 + 2.0 * inset;
            Fit {
                attachment: (index, available.to_bits(), inset.to_bits()),
                width: if available < wanted { available } else { wanted },
                truncated: wanted > available,
            }
        },
    );
    let bits = |value: f64| if value.is_nan() { "nan".to_string() } else { format!("{:x}", value.to_bits()) };
    let mut output = bits(packed.total_height);
    for (index, available, inset) in packed.attachments {
        write!(output, " {index}:{}:{}", bits(f64::from_bits(available)), bits(f64::from_bits(inset)))
            .expect("written");
    }
    for frame in packed.frames {
        for value in [frame.x, frame.y, frame.width, frame.height] {
            write!(output, " {}", bits(value)).expect("written");
        }
    }
    output
}

#[allow(dead_code)]
fn main() {
    let text = std::io::read_to_string(std::io::stdin()).expect("lines");
    for line in text.lines() {
        println!("{}", answer(line));
    }
}
