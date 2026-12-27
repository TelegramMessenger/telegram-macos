//! One line of words is one case; compare.py's Swift program reads the same lines and prints the same answers.
use std::str::SplitWhitespace;
use telegram_news_rail::{Edge, Follow, Placement, Reading, Relay, Run, Runs, Tabs, Viewport};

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
        "T" => {
            let (version, posts, height) = (int(words), int(words), float(words));
            let runs =
                (0..int(words)).map(|_| Run { first: int(words), last: int(words), top: float(words) }).collect();
            let identities: Vec<_> = (0..int(words)).map(|_| Some(word(words)).filter(|id| *id != "-")).collect();
            let Some(table) = Runs::new(version, runs, &identities, posts, height).expect("ASCII") else {
                return "nil".to_owned();
            };
            for _ in 0..int(words) {
                let (identity, fraction) = (word(words), float(words));
                out.push(table.run(identity).expect("ASCII").map_or("-".to_owned(), |run| run.to_string()));
                out.push(
                    table
                        .placement(identity, fraction)
                        .expect("ASCII")
                        .map_or("-".to_owned(), |p| format!("{},{},{}", bits(p.top), p.ordinal, bits(p.follow))),
                );
            }
        }
        "V" => {
            let [offset, height, top, bottom, content, mark, follow] = [(); 7].map(|()| float(words));
            let Some(viewport) = Viewport::new(offset, height, top, bottom, content) else { return "nil".to_owned() };
            let placement = Placement { top: mark, ordinal: 0, follow };
            out.push(bits(viewport.follow_offset(&placement)));
            out.push(match viewport.edge(&placement) {
                Some(Edge::Above) => "above".to_owned(),
                Some(Edge::Below) => "below".to_owned(),
                None => "-".to_owned(),
            });
        }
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
