//! One line of words is one case; compare.py's Swift program reads the same lines and prints the same answers.
use std::str::SplitWhitespace;
use telegram_news_anchors::{
    Frame, ModeAnchor, ModeSwitch, Parked, Rows, Scroll, Update, Waiting, anchor_through, ends, holds, reading_row,
};

fn word<'a>(words: &mut SplitWhitespace<'a>) -> &'a str {
    words.next().expect("a word")
}

fn int(words: &mut SplitWhitespace) -> i64 {
    word(words).parse().expect("a number")
}

fn count(words: &mut SplitWhitespace) -> usize {
    word(words).parse().expect("a count")
}

fn id(words: &mut SplitWhitespace) -> u64 {
    word(words).parse().expect("an id")
}

fn float(words: &mut SplitWhitespace) -> f64 {
    f64::from_bits(u64::from_str_radix(word(words), 16).expect("bits"))
}

fn optional(words: &mut SplitWhitespace) -> Option<f64> {
    (int(words) == 1).then(|| float(words))
}

fn bits(value: f64) -> String {
    if value.is_nan() { "nan".to_owned() } else { format!("{:x}", value.to_bits()) }
}

fn frame(words: &mut SplitWhitespace) -> Frame {
    Frame { height: float(words), top_inset: float(words), bottom_inset: float(words) }
}

fn scroll(words: &mut SplitWhitespace) -> Scroll {
    match word(words) {
        "keep" => Scroll::Keep,
        "save" => Scroll::SaveVisible,
        "top" => Scroll::Top,
        _ => Scroll::Bottom(id(words)),
    }
}

fn name(scroll: Scroll) -> String {
    match scroll {
        Scroll::Keep => "keep".to_owned(),
        Scroll::SaveVisible => "save".to_owned(),
        Scroll::Top => "top".to_owned(),
        Scroll::Bottom(id) => format!("bottom{id}"),
    }
}

/// count, then (id, height, key) of every row, how many of them are placed, and the total height
fn rows(words: &mut SplitWhitespace) -> (Rows, Vec<Option<i64>>) {
    let (mut ids, mut heights, mut keys, mut offsets) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    for _ in 0..count(words) {
        ids.push(id(words));
        heights.push(float(words));
        keys.push((int(words) == 1).then(|| int(words)));
    }
    let mut y = 0.0;
    for &height in heights.iter().take(count(words)) {
        offsets.push(y);
        y += height;
    }
    (Rows::new(ids, heights, offsets, y).expect("rows"), keys)
}

fn mode_anchor(words: &mut SplitWhitespace) -> ModeAnchor {
    ModeAnchor { id: id(words), screen_top: optional(words), line: float(words), fraction: float(words) }
}

fn pair(value: Option<(i64, f64)>) -> String {
    value.map_or("-".to_owned(), |(key, offset)| format!("{key},{}", bits(offset)))
}

pub fn answer(line: &str) -> String {
    let words = &mut line.split_whitespace();
    let mut out: Vec<String> = Vec::new();
    match word(words) {
        "A" => {
            let (rows, keys) = rows(words);
            let changes: Vec<Update> = (0..count(words))
                .map(|_| Update {
                    deleted: (0..count(words)).map(|_| count(words)).collect(),
                    updated: (0..count(words)).map(|_| (count(words), id(words), float(words))).collect(),
                })
                .collect();
            let line = optional(words);
            let (offset, inset) = (float(words), float(words));
            out.push(pair(anchor_through(&rows, &keys, &changes, line, offset, inset)));
            let (wanted, line, shown, keeps) = (id(words), float(words), float(words), int(words) == 1);
            out.push(ModeAnchor::of(&rows, wanted, line, shown, keeps, offset).map_or("-".to_owned(), |a| {
                let dy = a.moved(shown);
                let top = a.screen_top.map_or("-".to_owned(), bits);
                format!("{},{top},{},{},{},{}", a.id, bits(a.line), bits(a.fraction), bits(dy.line), bits(dy.top(line)))
            }));
        }
        "M" => {
            let (before, _) = rows(words);
            let offset = float(words);
            let switch = ModeSwitch::new(&before, offset);
            let (after, keys) = rows(words);
            let anchor = (int(words) == 1).then(|| mode_anchor(words));
            let landing = switch.landing(&after, &keys, anchor, &frame(words));
            out.push(pair(landing.position));
            out.push(bits(landing.top));
            out.push(format!("{},{}", bits(landing.build.start), bits(landing.build.end)));
        }
        "R" => {
            let first = count(words);
            let offset = float(words);
            let offsets: Vec<f64> = (0..count(words)).map(|_| float(words)).collect();
            let heights: Vec<f64> = (0..count(words)).map(|_| float(words)).collect();
            let row = reading_row(first, offset, &offsets, &heights, &frame(words));
            out.push(row.map_or("-".to_owned(), |(index, offset)| format!("{index},{}", bits(offset))));
            let (wanted, placed, row_top) = (float(words), optional(words), optional(words));
            let gone = int(words) == 1;
            let (scrolled, most) = (float(words), float(words));
            out.push(ends(wanted, placed, row_top, gone, scrolled, most).to_string());
            out.push(holds(scroll(words), scrolled).to_string());
        }
        "P" => {
            let mut parked = Parked::default();
            for _ in 0..count(words) {
                if word(words) == "add" {
                    let scroll = scroll(words);
                    let (rows, _) = rows(words);
                    parked.add(scroll, &rows, float(words), float(words));
                    out.push(parked.count.to_string());
                } else {
                    let (count, scroll, anchor) = parked.take();
                    let anchor = anchor.map_or("-".to_owned(), |(id, offset)| format!("{id},{}", bits(offset)));
                    out.push(format!("{count},{},{anchor}", name(scroll)));
                }
            }
        }
        _ => {
            let mut waiting = Waiting::<Scroll>::default();
            for _ in 0..count(words) {
                match word(words) {
                    "add" => {
                        let scroll = scroll(words);
                        waiting.add(scroll, float(words));
                    }
                    "holds" => {
                        let scroll = scroll(words);
                        let (moves, touches) = (int(words) == 1, int(words) == 1);
                        out.push(waiting.holds(scroll, || moves, || touches).to_string());
                    }
                    "touched" => {
                        let at = optional(words);
                        out.push(waiting.is_touched(at, float(words)).to_string());
                    }
                    _ => out.push(waiting.take().into_iter().map(name).collect::<Vec<_>>().join("+")),
                }
                out.push(waiting.len().to_string());
            }
        }
    }
    out.join(" ")
}
