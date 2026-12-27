#![forbid(unsafe_code)]

use telegram_news_changes::viewed::{Mark, State::*, encode, restore};

fn bytes(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

fn compare(line: &str) {
    let (data, expected) = line.split_once('|').unwrap();
    let live = [
        Mark {
            identity: "a",
            state: Read,
        },
        Mark {
            identity: "e\u{301}",
            state: Skimmed,
        },
        Mark {
            identity: "live",
            state: Read,
        },
    ];
    let actual = restore(&bytes(data), &live).map(|marks| encode(&marks).into_bytes());
    assert_eq!(actual, (expected != "-").then(|| bytes(expected)), "{line}");
}

#[test]
fn swift() {
    for line in include_str!("viewed.txt").lines() {
        compare(line);
    }
    if let Some(path) = std::env::var_os("NEWS_VIEWED_CASES") {
        for line in std::fs::read_to_string(path).unwrap().lines() {
            compare(line);
        }
    }
}

#[test]
fn file_and_line_limits() {
    let mut data = b"r\ta\n".to_vec();
    data.resize(4 * 1024 * 1024 - 1, b'\n');
    assert_eq!(restore(&data, &[]).unwrap().len(), 1);
    data.push(b'\n');
    assert!(restore(&data, &[]).is_none());
    let text = "r\ta\n".to_owned() + &"x\n\n".repeat(5000);
    assert!(restore(text.as_bytes(), &[]).is_none());
    assert!(restore(&text.as_bytes()[..text.len() - 3], &[]).is_some());
}

#[test]
fn trim_after_merging_and_save_only_the_tail() {
    let names: Vec<_> = (0..5501).map(|i| i.to_string()).collect();
    let live: Vec<_> = names
        .iter()
        .skip(1)
        .map(|identity| Mark {
            identity,
            state: Read,
        })
        .collect();
    let full = restore(b"s\t0", &live[..5499]).unwrap();
    assert_eq!(full.len(), 5500);
    assert_eq!(full[0].identity, "0");
    assert_eq!(encode(&full), encode(&live[499..5499]));
    assert_eq!(restore(b"s\t0", &live).unwrap(), live[500..]);
}
