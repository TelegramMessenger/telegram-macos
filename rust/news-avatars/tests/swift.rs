#![forbid(unsafe_code)]

use std::fmt::Write;
use std::io::{BufRead, BufReader};
use telegram_news_avatars::{Avatar, Row, rebuild};

fn compare(line: &str) {
    let (input, expected) = line.split_once(" |").unwrap();
    let mut fields = input.split_whitespace();
    let mut number = || fields.next().unwrap().parse::<f64>().unwrap();
    let (top, inset, height, count) = (number(), number(), number(), number() as usize);
    let rows: Vec<_> = (0..count)
        .map(|_| {
            let channel = number() as i64;
            Row {
                channel: (channel != 0).then_some(channel),
                height: number(),
                gallery_top: number(),
                gallery_height: number(),
                gallery_offset: number(),
            }
        })
        .collect();
    let placement = rebuild(&rows, top, inset, height);
    let mut got = String::new();
    for run in placement.runs {
        write!(
            got,
            " {}-{}:{:x}:{:x}",
            run.rows.start,
            run.rows.end - 1,
            run.top.to_bits(),
            run.bottom.to_bits()
        )
        .unwrap();
    }
    got.push_str(" |");
    for avatar in placement.rows {
        match avatar {
            None => got.push_str(" -"),
            Some(Avatar::Hidden) => got.push_str(" hidden:0"),
            Some(Avatar::Own(x)) => write!(got, " own:{:x}", x.to_bits()).unwrap(),
            Some(Avatar::End(x)) => write!(got, " end:{:x}", x.to_bits()).unwrap(),
        }
    }
    got.push_str(" |");
    for p in placement.pinned {
        write!(
            got,
            " {}:{}:{:x}:{:x}",
            p.first,
            p.owner,
            p.x.to_bits(),
            p.y.to_bits()
        )
        .unwrap();
    }
    assert_eq!(got, expected, "{input}");
}

#[test]
fn swift_rebuilds() {
    for line in include_str!("swift.txt").lines() {
        compare(line);
    }
    if let Some(path) = std::env::var_os("AVATAR_CASES") {
        let cases = BufReader::new(std::fs::File::open(path).unwrap());
        for line in cases.lines() {
            compare(&line.unwrap());
        }
    }
}
