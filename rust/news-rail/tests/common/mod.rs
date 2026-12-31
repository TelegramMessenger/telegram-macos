use std::str::SplitWhitespace;
use telegram_news_rail::{Follow, Reading, Relay, Tabs};

fn word<'a>(words: &mut SplitWhitespace<'a>) -> &'a str {
    words.next().expect("a word")
}

fn int(words: &mut SplitWhitespace) -> i64 {
    word(words).parse().expect("a number")
}

fn float(words: &mut SplitWhitespace) -> f64 {
    f64::from_bits(u64::from_str_radix(word(words), 16).expect("bits"))
}

fn bits(value: f64) -> String {
    if value.is_nan() { "nan".to_owned() } else { format!("{:x}", value.to_bits()) }
}

pub fn answer(line: &str) -> String {
    let words = &mut line.split_whitespace();
    let mut out = Vec::new();
    match word(words) {
        "S" => {
            let mut tabs = Tabs::default();
            for _ in 0..int(words) {
                match word(words) {
                    "expect" => tabs.expect(),
                    "forget" => tabs.forget(),
                    "switch" => {
                        let tab = int(words);
                        let offset = (int(words) == 1).then(|| float(words));
                        tabs.will_switch(tab, offset);
                    }
                    "waits" => out.push(tabs.waits(int(words)).to_string()),
                    "saved" => out.push(tabs.saved_offset(int(words)).map_or("-".to_owned(), bits)),
                    _ => tabs.placed(int(words)),
                }
                out.push(tabs.is_pending().to_string());
            }
        }
        _ => {
            let mut relay = Relay::default();
            for _ in 0..int(words) {
                let operation = word(words);
                let reading = Reading {
                    identity: word(words),
                    fraction: float(words),
                    jumps: int(words) == 1,
                    snaps: int(words) == 1,
                };
                match operation {
                    "sent" => relay.sent = Some(reading),
                    "snaps" => {
                        out.push(relay.snaps(Some(&reading)).expect("ASCII").to_string());
                        out.push(relay.snaps(None).expect("ASCII").to_string());
                    }
                    _ => {
                        let take = relay.take(&reading, float(words)).expect("ASCII");
                        let follow = match take.follow {
                            Follow::None => "none",
                            Follow::Jump => "jump",
                            Follow::Glide => "glide",
                        };
                        out.push(format!("{},{follow}", take.sends));
                    }
                }
            }
        }
    }
    out.join(" ")
}
