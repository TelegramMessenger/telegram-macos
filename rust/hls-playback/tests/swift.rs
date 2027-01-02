use std::{collections::HashMap, fmt::Write as _, ops::Range};
use telegram_hls_playback::{
    Key, Level, Timing, Track,
    player::{Event, Links, Order, Player, Quality},
};

const SWIFT: &str = include_str!("swift.txt");

fn number(word: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(word, 16).expect("bits"))
}

fn option(word: &str) -> Option<f64> {
    (word != "-").then(|| number(word))
}

fn bits(value: f64) -> String {
    format!("{:x}", value.to_bits())
}

fn option_bits(value: Option<f64>) -> String {
    value.map_or("-".into(), bits)
}

/// The Swift numbered its loads and its timers apart, in the order of their start.
#[derive(Default)]
struct Numbers {
    loads: Vec<u64>,
    timers: Vec<u64>,
}

fn id(known: &[u64], number: &str) -> u64 {
    known[number.parse::<usize>().unwrap() - 1]
}

fn opened(words: &[&str], links: &Links) -> Player {
    let quality = |(file, words): (usize, &&str)| {
        let mut numbers = words.split(':').map(|word| word.parse().unwrap());
        let mut next = || numbers.next().unwrap();
        Quality { level: Level { key: next(), height: next(), bandwidth: next() }, file: file as i64, size: i64::MAX }
    };
    let qualities: Vec<_> = words[3..].iter().enumerate().map(quality).collect();
    let start = qualities[words[2].parse::<usize>().unwrap()].level.key;
    Player::new(7, qualities, start, links.clone(), number(words[1]))
}

fn step(player: &mut Player, numbers: &mut Numbers, now: f64, words: &[&str]) -> Vec<Order> {
    let whole = |place: usize| words[place].parse::<usize>().unwrap();
    let is = |place: usize| words[place] == "true";
    let (ranges, text): (Vec<Range<i64>>, String);
    let event = match words[0] {
        "disk" => {
            let ends: Vec<i64> = words[2..].iter().map(|word| word.parse().unwrap()).collect();
            ranges = ends.chunks(2).map(|ends| ends[0]..ends[1]).collect();
            Event::OnDisk { level: whole(1), ranges: &ranges }
        }
        "list" => {
            text = words[2].replace(';', "\n");
            Event::Playlist { level: whole(1), text: (words[2] != "-").then_some(text.as_bytes()) }
        }
        "made" => {
            let track = |place: usize| Some(Track { start: option(words[place])?, duration: number(words[place + 1]) });
            let timing = track(3).map(|audio| Timing { audio: Some(audio), video: track(5), codec: None });
            Event::Made { key: Key { level: whole(1), index: whole(2) }, timing }
        }
        "net" => Event::Network { name: words[1], speed: option(words[2]) },
        "fetched" => Event::Fetched { id: id(&numbers.loads, words[1]) },
        "failed" => Event::FetchFailed { id: id(&numbers.loads, words[1]) },
        "timer" => Event::Timer { id: id(&numbers.timers, words[1]) },
        "pick" => Event::Pick(words[1].parse().ok()),
        "playhead" => Event::Playhead { position: number(words[1]), is_playing: is(2), rate: number(words[3]) },
        "seek" => Event::Seek { position: number(words[1]) },
        "status" => Event::Status { is_buffering: is(1), is_play_requested: is(2) },
        "online" => Event::Online(is(1)),
        "loading" => Event::Loading { level: whole(1), is_loading: is(2) },
        "will" => Event::WillSeek,
        "play" => Event::Play,
        "pause" => Event::Pause,
        "frame" => Event::FirstFrame,
        "close" => Event::Close,
        word => panic!("{word}"),
    };
    player.step(event, now)
}

/// An order as the Swift recorded it. It fetched the playlists elsewhere and said other things about them, and it left
/// the file of a part that failed.
fn line(order: Order, numbers: &mut Numbers, has_failed: bool) -> Option<String> {
    let keys = |keys: &[Key]| keys.iter().map(|key| format!(" {}.{}", key.level, key.index)).collect::<String>();
    Some(match order {
        Order::Fetch { id, level, range } => {
            numbers.loads.push(id);
            format!("F {} {level} {} {}", numbers.loads.len(), range.start, range.end)
        }
        Order::Cancel { id } => format!("C {}", numbers.loads.iter().position(|load| *load == id)? + 1),
        Order::Timer { id, delay } => {
            numbers.timers.push(id);
            format!("T {} {}", numbers.timers.len(), bits(delay))
        }
        Order::Make { key, init, data } => {
            format!("M {} {} {} {} {} {}", key.level, key.index, init.start, init.end, data.start, data.end)
        }
        Order::Remove { .. } if has_failed => return None,
        Order::Remove { keys: removed } => format!("R{}", keys(&removed)),
        Order::Show { parts, duration, not_before } => {
            let mut line = format!("B {} {}", option_bits(duration), option_bits(not_before));
            for part in parts {
                let _ = write!(line, "{}:{}:{}", keys(&[part.key]), bits(part.start), bits(part.end));
            }
            line
        }
        Order::Look { level } => format!("K {level}"),
        Order::Hurry(is_in_hurry) => format!("H {is_in_hurry}"),
        Order::Log { text, .. } if text.starts_with("playlist ") || text.starts_with("disk state ") => return None,
        Order::Log { text, .. } => format!("L {text}"),
        Order::FetchPlaylist { .. } => return None,
    })
}

#[test]
fn a_player_does_what_the_swift_did() {
    let (mut links, mut players) = (Links::default(), HashMap::new());
    let (mut events, mut rows) = (0, SWIFT.lines().peekable());
    while let Some(row) = rows.next() {
        let words: Vec<_> = row.split(' ').collect();
        match words[0] {
            "N" => {
                links = Links::default();
                players.clear();
            }
            "O" => {
                players.insert(words[1], (opened(&words[1..], &links), Numbers::default()));
            }
            "E" => {
                let (player, numbers) = players.get_mut(words[1]).unwrap();
                let orders = step(player, numbers, number(words[2]), &words[3..]);
                let has_failed = words.ends_with(&["-"; 4]);
                let lines = orders.into_iter().filter_map(|order| line(order, numbers, has_failed));
                let mut lines: Vec<_> = lines.collect();
                lines.push(format!("S {}", player.shown_level()));
                for line in lines {
                    assert_eq!(rows.next(), Some(line.as_str()), "{row}");
                }
                assert!(rows.peek().is_none_or(|row| ["N ", "O ", "E "].iter().any(|start| row.starts_with(start))));
                events += 1;
            }
            _ => panic!("{row}"),
        }
    }
    assert_eq!(events, 1_683);
}
