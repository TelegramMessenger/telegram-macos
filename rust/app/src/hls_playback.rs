//! One call for adaptive video: an open player or the line of a broadcast behind `id`, what belongs to neither behind 0.
//! Every number is eight bytes, and a text or the bytes of a segment come last. An unknown time is not a number.

use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::{
    ops::Range,
    sync::{LazyLock, Mutex},
};
use telegram_hls_playback::{
    Key, Level, Line, Load, Picture, Playlist, Timing, Track, bar,
    player::{Event, Links, Order, Player, Quality, Topic},
    quality, timing,
};

border! {
    answer telegram_hls = call;
}

static LINKS: LazyLock<Links> = LazyLock::new(Links::default);

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn word(&mut self) -> Option<u64> {
        let (word, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(u64::from_le_bytes(*word))
    }

    fn whole(&mut self) -> Option<i64> {
        self.word().map(u64::cast_signed)
    }

    fn index(&mut self) -> Option<usize> {
        self.word()?.try_into().ok()
    }

    fn real(&mut self) -> Option<f64> {
        self.word().map(f64::from_bits)
    }

    fn known(&mut self) -> Option<Option<f64>> {
        self.real().map(|number| (!number.is_nan()).then_some(number))
    }

    fn flag(&mut self) -> Option<bool> {
        self.word().map(|word| word != 0)
    }

    fn picked(&mut self) -> Option<Option<i64>> {
        let (is_picked, key) = (self.flag()?, self.whole()?);
        Some(is_picked.then_some(key))
    }

    fn track(&mut self) -> Option<Option<Track>> {
        let (start, duration) = (self.known()?, self.real()?);
        Some(start.map(|start| Track { start, duration }))
    }

    fn level(&mut self, levels: &[Level]) -> Option<usize> {
        let key = self.whole()?;
        levels.iter().position(|level| level.key == key)
    }

    fn part(&mut self, levels: &[Level]) -> Option<Key> {
        Some(Key { level: self.level(levels)?, index: self.index()? })
    }

    fn rest<T>(&mut self, read: impl Fn(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        let mut items = Vec::new();
        while !self.0.is_empty() {
            items.push(read(self)?);
        }
        Some(items)
    }

    fn text(&self) -> Option<&'a str> {
        str::from_utf8(self.0).ok()
    }
}

fn real(number: Option<f64>) -> i64 {
    number.unwrap_or(f64::NAN).to_bits().cast_signed()
}

fn ends(range: &Range<i64>) -> [i64; 2] {
    [range.start, range.end]
}

fn whole(number: usize) -> i64 {
    number.try_into().unwrap_or(i64::MAX)
}

fn pack(numbers: impl IntoIterator<Item = i64>) -> Vec<u8> {
    numbers.into_iter().flat_map(i64::to_le_bytes).collect()
}

fn call(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let mut input = Input(input);
    let Some(step) = input.word() else {
        return bytes(|| None);
    };
    match (id, step) {
        (0, 0) => keep(|_| 0, || open(input).map(Mutex::new)),
        (0, 1) => keep(|_| 0, || Some(Mutex::new(Line::new(LINKS.clone())))),
        (0, _) => bytes(|| look(step, input)),
        _ => bytes(|| match find::<Mutex<Player>>(id) {
            Some(player) => play(&mut *player.lock().ok()?, step, input),
            None => broadcast(&mut *find::<Mutex<Line>>(id)?.lock().ok()?, step, input),
        }),
    }
}

fn open(mut input: Input) -> Option<Player> {
    let (name, start, now) = (input.whole()?, input.whole()?, input.real()?);
    let qualities = input.rest(|input| {
        let [key, height, file, size] = [input.whole()?, input.whole()?, input.whole()?, input.whole()?];
        Some(Quality::new(key, height, file, size, input.known()?))
    })?;
    (!qualities.is_empty()).then(|| Player::new(name, qualities, start, LINKS.clone(), now))
}

/// Takes the size of a file and its head. Answers for the sound and then the picture whether there is any, its start and
/// its length, and last the number of the codec.
fn look(step: u64, mut input: Input) -> Option<Vec<u8>> {
    match step {
        2 => {
            let seconds = input.real()?;
            Some(pack(ends(&Playlist::parse(input.0).ok()?.opening(seconds)?)))
        }
        3 => {
            let (file, size) = (input.whole()?, input.whole()?);
            let Playlist { init, segments, .. } = Playlist::of_file(input.0, file, size).ok()?;
            let segments = segments.iter().flat_map(|segment| {
                let [start, end] = ends(&segment.bytes);
                [real(Some(segment.start)), real(Some(segment.end())), start, end]
            });
            Some(pack(ends(&init).into_iter().chain(segments)))
        }
        4 => {
            let picked = input.picked()?;
            Some(pack([quality(&input.rest(Input::whole)?, picked)?]))
        }
        5 => {
            let size = input.word()?.try_into().ok()?;
            let Timing { audio, video, codec } = timing(input.0, size)?;
            let times = [audio, video].into_iter().flat_map(|track| {
                let Track { start, duration } = track.unwrap_or(Track { start: 0.0, duration: 0.0 });
                [i64::from(track.is_some()), real(Some(start)), real(Some(duration))]
            });
            Some(pack(times.chain([video.and(codec).map_or(0, |codec| codec as i64)])))
        }
        _ => None,
    }
}

fn play(player: &mut Player, step: u64, mut input: Input) -> Option<Vec<u8>> {
    let levels = player.levels();
    let ranges;
    let now = input.real()?;
    let event = match step {
        0 => {
            let level = input.level(levels)?;
            ranges = input.rest(|input| Some(input.whole()?..input.whole()?))?;
            Event::OnDisk { level, ranges: &ranges }
        }
        1 => Event::Loading { level: input.level(levels)?, is_loading: input.flag()? },
        2 => Event::Playlist { level: input.level(levels)?, text: input.flag()?.then_some(input.0) },
        3 => Event::Fetched { id: input.word()? },
        4 => Event::FetchFailed { id: input.word()? },
        5 => Event::Timer { id: input.word()? },
        6 => {
            let (key, audio, video) = (input.part(levels)?, input.track()?, input.track()?);
            let is_empty = audio.is_none() && video.is_none();
            Event::Made { key, timing: (!is_empty).then_some(Timing { audio, video, codec: None }) }
        }
        7 => Event::Network { speed: input.known()?, name: input.text()? },
        8 => Event::Online(input.flag()?),
        9 => Event::Pick(match input.picked()? {
            Some(key) => Some(levels.iter().position(|level| level.key == key)?),
            None => None,
        }),
        10 => Event::Playhead { position: input.real()?, is_playing: input.flag()?, rate: input.real()? },
        11 => Event::Seek { position: input.real()? },
        12 => Event::Status { is_buffering: input.flag()?, is_play_requested: input.flag()? },
        13 => Event::FirstFrame,
        14 => Event::WillSeek,
        15 => Event::Play,
        16 => Event::Pause,
        17 => Event::Close,
        18 => {
            let mut offered: Vec<_> = player.offered_levels().into_iter().map(|level| levels[level].key).collect();
            offered.sort_unstable_by(|one, other| other.cmp(one));
            return Some(pack([levels[player.shown_level()].key].into_iter().chain(offered)));
        }
        _ => return None,
    };
    let orders = player.step(event, now);
    let mut answer = Vec::new();
    for order in &orders {
        write(order, player.levels(), &mut answer);
    }
    Some(answer)
}

/// The kind of an order, how many numbers it has, the numbers, and the length of its text before the text.
fn write(order: &Order, levels: &[Level], answer: &mut Vec<u8>) {
    let key = |level: usize| levels[level].key;
    let mut text = "";
    let (kind, numbers): (u8, Vec<i64>) = match order {
        Order::Fetch { id, level, range } => (0, vec![id.cast_signed(), key(*level), range.start, range.end]),
        Order::FetchPlaylist { id, level } => (1, vec![id.cast_signed(), key(*level)]),
        Order::Cancel { id } => (2, vec![id.cast_signed()]),
        Order::Timer { id, delay } => (3, vec![id.cast_signed(), real(Some(*delay))]),
        Order::Make { key: part, init, data } => {
            (4, vec![key(part.level), whole(part.index), init.start, init.end, data.start, data.end])
        }
        Order::Remove { keys } => (5, keys.iter().flat_map(|part| [key(part.level), whole(part.index)]).collect()),
        Order::Show { parts, duration, not_before } => {
            let (ranges, end) = bar(parts, *duration).unwrap_or((Vec::new(), -1));
            let head = [real(*duration), real(*not_before), end, whole(ranges.len())];
            let parts = parts.iter().flat_map(|part| {
                [key(part.key.level), whole(part.key.index), real(Some(part.start)), real(Some(part.end))]
            });
            (6, head.into_iter().chain(ranges.iter().flat_map(ends)).chain(parts).collect())
        }
        Order::Look { level } => (7, vec![key(*level)]),
        Order::Hurry(is_first) => (8, vec![i64::from(*is_first)]),
        Order::Log { topic, text: line } => {
            text = line;
            (
                9,
                vec![match topic {
                    Topic::Steps => 0,
                    Topic::Start => 1,
                    Topic::Session => 2,
                }],
            )
        }
    };
    let count = |length: usize| u32::try_from(length).unwrap_or(u32::MAX).to_le_bytes();
    answer.push(kind);
    answer.extend(count(numbers.len()));
    answer.extend(pack(numbers));
    answer.extend(count(text.len()));
    answer.extend_from_slice(text.as_bytes());
}

fn broadcast(line: &mut Line, step: u64, mut input: Input) -> Option<Vec<u8>> {
    Some(match step {
        0 => {
            line.set_network(input.text()?);
            Vec::new()
        }
        1 => pack([real(line.estimate()), real(Some(line.first_byte()))]),
        2 => line.begin(input.real()?).0.to_le_bytes().into(),
        3 => pack([real(Some(line.end(Load(input.word()?), input.real()?)))]),
        4 => {
            line.cancel(Load(input.word()?), input.real()?);
            Vec::new()
        }
        5 => {
            line.answered(input.real()?);
            Vec::new()
        }
        6 => {
            line.sample(input.whole()?, input.real()?, input.flag()?, input.real()?);
            Vec::new()
        }
        7 => {
            let now = input.real()?;
            let picture = Picture {
                level: input.index()?,
                bottom: input.index()?,
                top: input.index()?,
                last_level: input.picked()?.and_then(|level| level.try_into().ok()),
                bandwidths: [input.whole()?, input.whole()?, input.whole()?],
                bytes: input.whole()?,
                elapsed_ms: input.real()?,
                starvation: input.real()?,
            };
            pack([whole(line.give_up(&picture, now)?)])
        }
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const PLAYLIST: &str = "#EXTM3U\n#EXT-X-MAP:URI=\"mtproto:72\",BYTERANGE=\"1000@0\"\n#EXTINF:5,\n\
        #EXT-X-BYTERANGE:2000@1000\nmtproto:72\n#EXTINF:4,\n#EXT-X-BYTERANGE:3000@3000\nmtproto:72\n";

    fn ask(id: u64, numbers: &[i64], rest: &[u8]) -> Option<Vec<u8>> {
        let answer = call(id, &[&pack(numbers.iter().copied())[..], rest].concat());
        let bytes = (answer.id != 0).then(|| find::<Vec<u8>>(answer.id).expect("an answer").to_vec());
        loom_bridge::loom_bridge_free(answer.id);
        bytes
    }

    fn time(seconds: f64) -> i64 {
        real(Some(seconds))
    }

    fn numbers(bytes: &[u8]) -> Vec<i64> {
        let (words, []) = bytes.as_chunks::<8>() else { panic!("{bytes:?}") };
        words.iter().map(|word| i64::from_le_bytes(*word)).collect()
    }

    fn orders(mut bytes: &[u8]) -> Vec<(u8, Vec<i64>, String)> {
        let mut take = |length: usize| {
            let (head, rest) = bytes.split_at_checked(length)?;
            bytes = rest;
            Some(head)
        };
        let length = |bytes: &[u8]| u32::from_le_bytes(bytes.try_into().expect("four bytes")) as usize;
        let mut orders = Vec::new();
        while let Some(&[kind]) = take(1) {
            let count = length(take(4).expect("a count"));
            let list = numbers(take(8 * count).expect("numbers"));
            let count = length(take(4).expect("a length"));
            orders.push((kind, list, str::from_utf8(take(count).expect("a text")).expect("UTF-8").to_owned()));
        }
        assert_eq!(bytes, []);
        orders
    }

    fn opened() -> u64 {
        let small = [360, 360, 36, 9000, time(9.0)];
        let large = [720, 720, 72, 90_000, time(9.0)];
        let id = call(0, &pack([0, 7, 720, time(0.0)].into_iter().chain(large).chain(small))).id;
        assert_ne!(id, 0);
        id
    }

    fn told(id: u64, numbers: &[i64], rest: &[u8]) -> Vec<(u8, Vec<i64>, String)> {
        let (&step, numbers) = numbers.split_first().expect("a step");
        orders(&ask(id, &[&[step, time(1.0)], numbers].concat(), rest).expect("orders"))
    }

    #[test]
    fn the_app_knows_a_level_by_its_quality() {
        let id = opened();
        assert_eq!(told(id, &[0, 360], &[]), []);
        let [(9, _, text)] = &told(id, &[0, 720, 0, 3000], &[])[..] else { panic!("one line for the log") };
        assert_eq!(text, "disk state known ms=1000");
        assert_eq!(told(id, &[2, 360, 0], &[]).iter().find(|order| order.0 == 1).map(|order| order.1[1]), Some(360));
        let steps = told(id, &[2, 720, 1], PLAYLIST.as_bytes());
        assert_eq!(
            steps.iter().find(|order| order.0 == 4),
            Some(&(4, vec![720, 0, 0, 1000, 1000, 3000], String::new()))
        );
        assert!(steps.iter().any(|(kind, topic, text)| (*kind, &topic[..]) == (9, &[0]) && text.contains("level=720")));

        let steps = told(id, &[6, 720, 0, time(0.0), time(5.0), time(0.0), time(5.0)], &[]);
        let shown = steps.iter().find(|order| order.0 == 6).expect("the part is shown");
        let unknown = real(None);
        let part = [720, 0, time(0.0), time(5.0)];
        assert_eq!(shown.1, [&[time(9.0), unknown, 9000, 1, 0, 5200][..], &part].concat());
        assert_eq!(steps.iter().find(|order| order.0 == 0).map(|order| &order.1[1..]), Some(&[720, 3000, 6000][..]));
        assert_eq!(numbers(&ask(id, &[18, 0], &[]).expect("the qualities")), [720, 720, 360]);

        assert_eq!(told(id, &[9, 1, 360], &[]).first().map(|order| &order.2[..]), Some("manual level=360"));
        for unknown in
            [&[0, time(1.0), 480, 0, 10][..], &[1, time(1.0), 480, 1], &[2, time(1.0), 480, 0], &[9, time(1.0), 1, 480]]
        {
            assert_eq!(ask(id, unknown, &[]), None);
        }
        assert_eq!(told(id, &[17], &[]).last().map(|order| &order.1[..]), Some(&[2][..]));
        assert!(loom_bridge::loom_bridge_free(id));
        assert_eq!(ask(id, &[13, 0], &[]), None);
    }

    #[test]
    fn a_part_that_could_not_be_made_is_a_failure() {
        let id = opened();
        for known in [&[0, 360][..], &[0, 720, 0, 3000], &[2, 360, 0]] {
            told(id, known, &[]);
        }
        assert!(told(id, &[2, 720, 1], PLAYLIST.as_bytes()).iter().any(|order| order.0 == 4));
        let none = real(None);
        let steps = told(id, &[6, 720, 0, none, none, none, none], &[]);
        assert!(steps.iter().any(|order| order.2.contains("append failed level=720 index=0")), "{steps:?}");
        assert_eq!(steps.iter().find(|order| order.0 == 5).map(|order| &order.1[..]), Some(&[720, 0][..]));
        assert_eq!(steps.iter().find(|order| order.0 == 7).map(|order| &order.1[..]), Some(&[720][..]));
        assert!(steps.iter().all(|order| order.0 != 6));
        assert!(loom_bridge::loom_bridge_free(id));
    }

    #[test]
    fn a_video_without_qualities_does_not_open() {
        assert_eq!(call(0, &pack([0, 7, 720, 0])).id, 0);
        assert_eq!(call(0, &pack([0, 7, 720, 0, 720, 720, 72])).id, 0);
    }

    #[test]
    fn what_needs_no_player() {
        assert_eq!(ask(0, &[5, 13], b"not a segment"), None);
        assert_eq!(ask(0, &[2, time(1.0)], PLAYLIST.as_bytes()).map(|bytes| numbers(&bytes)), Some(vec![0, 3000]));
        assert_eq!(ask(0, &[2, time(1.0)], b"#EXTM3U"), None);
        let segments = [0, 1000, time(0.0), time(5.0), 1000, 3000, time(5.0), time(9.0), 3000, 6000];
        assert_eq!(ask(0, &[3, 72, 6000], PLAYLIST.as_bytes()).map(|bytes| numbers(&bytes)), Some(segments.to_vec()));
        assert_eq!(ask(0, &[3, 73, 6000], PLAYLIST.as_bytes()), None);
        assert_eq!(ask(0, &[3, 72, 5999], PLAYLIST.as_bytes()), None);
        assert_eq!(ask(0, &[4, 1, 480, 360, 720, 480], &[]).map(|bytes| numbers(&bytes)), Some(vec![480]));
        assert_eq!(ask(0, &[4, 0, 0, 360, 720, 480], &[]).map(|bytes| numbers(&bytes)), Some(vec![720]));
        assert_eq!(ask(0, &[4, 0, 0], &[]), None);
    }

    #[test]
    fn a_broadcast_measures_its_network() {
        let id = call(0, &pack([1])).id;
        assert_eq!(ask(id, &[0], "bridge test".as_bytes()), Some(Vec::new()));
        assert_eq!(numbers(&ask(id, &[1], &[]).expect("a look")), [real(None), time(0.1)]);
        let load = numbers(&ask(id, &[2, time(1.0)], &[]).expect("a load"))[0];
        assert_eq!(ask(id, &[3, load, time(3.0)], &[]).map(|bytes| numbers(&bytes)), Some(vec![time(2.0)]));
        assert_eq!(ask(id, &[5, time(40.0)], &[]), Some(Vec::new()));
        assert_eq!(ask(id, &[6, 100_000, time(2.0), 0, time(3.0)], &[]), Some(Vec::new()));
        let [estimate, first_byte] = numbers(&ask(id, &[1], &[]).expect("a look"))[..] else { panic!() };
        assert_eq!((estimate, first_byte), (time(400_000.0), time(0.04)));
        let picture =
            |last| [7, time(3.0), 2, 0, 2, 1, last, 200_000, 600_000, 1_500_000, 187_500, time(600.0), time(1.0)];
        assert_eq!(ask(id, &picture(2), &[]).map(|bytes| numbers(&bytes)), Some(vec![0]));
        assert!(loom_bridge::loom_bridge_free(id));
    }

    #[test]
    fn a_cut_call_is_refused() {
        let (video, line) = (opened(), call(0, &pack([1])).id);
        for id in [0, video, line] {
            for step in (0..20).chain([-1]).filter(|step| (id, *step) != (video, 17)) {
                let whole = pack([step, 0, 720, 1, 2, 1, 0, 1, 1, 1, 1, 0, 0]);
                for length in 0..whole.len() {
                    loom_bridge::loom_bridge_free(call(id, &whole[..length]).id);
                }
            }
        }
        assert!(ask(video, &[18, 0], &[]).is_some() && ask(line, &[1], &[]).is_some());
    }
}
