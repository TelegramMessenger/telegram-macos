use crate::{
    avatar_video::{words, write},
    hls_playback::LINKS,
};
use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::{collections::BTreeMap, sync::Mutex};
use telegram_broadcast_timeline::{
    Mode, Quality,
    player::{EDGE, Event as Told, Look, Order as Asked, Part, Slow},
    session::Session,
    steps::{Event, Order},
    viewer::Viewer,
};
use telegram_hls_playback::{Line, Load, Picture};

border! {
    answer telegram_broadcast_open = open;
}
border! {
    fill telegram_broadcast_network = network;
    fill telegram_broadcast_step = step;
}

const QUALITIES: [Quality; 3] = [Quality::Thumbnail, Quality::Medium, Quality::Full];

const LISTENER: u64 = 0;
const STREAM: u64 = 1;

const MODES: [Mode; 3] = [Mode::None, Mode::Rtc, Mode::Broadcast];

enum Side {
    Listener(Session),
    Stream(Viewer),
}

struct Live {
    side: Side,
    line: Line,
    networks: Vec<String>,
    network: u64,
    loads: BTreeMap<(u32, u64), Load>,
}

#[derive(Default)]
struct Row {
    kind: u64,
    id: u64,
    level: u64,
    channel: i64,
    timestamp: i64,
    value: i64,
    time: f64,
}

fn open(kind: u64, _: &[u8]) -> LoomBridgeAnswer {
    let side = match kind {
        LISTENER => Side::Listener(Session::default()),
        STREAM => Side::Stream(Viewer::default()),
        _ => return keep(|_| 0, || None::<Mutex<Live>>),
    };
    keep(|_| 0, || Some(Mutex::new(Live::new(side))))
}

impl Side {
    fn is_done(&self) -> bool {
        match self {
            Side::Listener(session) => session.is_done(),
            Side::Stream(viewer) => viewer.is_done(),
        }
    }
}

fn with<R>(id: u64, work: impl FnOnce(&mut Live) -> Option<R>) -> Option<R> {
    let live = find::<Mutex<Live>>(id)?;
    let mut live = live.lock().ok()?;
    work(&mut live)
}

impl Live {
    fn new(side: Side) -> Self {
        Self {
            side,
            line: Line::new(LINKS.clone()),
            networks: vec!["unknown".to_owned()],
            network: 0,
            loads: BTreeMap::new(),
        }
    }

    fn join(&mut self, network: &str) {
        self.line.set_network(network);
        let known = self.networks.iter().position(|known| known == network);
        let place = known.unwrap_or_else(|| {
            self.networks.push(network.to_owned());
            self.networks.len() - 1
        });
        self.network = place as u64;
    }

    fn told(&mut self, event: Event, now: f64) -> (Order, bool) {
        let order = self.next(event, now);
        if order != Order::Keep {
            return (order, false);
        }
        let go_on = Told::Continue { quality: None };
        let go_on = Event::Player {
            play: 0,
            event: go_on,
        };
        (self.next(go_on, now), true)
    }

    fn next(&mut self, mut event: Event, now: f64) -> Order {
        if let Event::Player { play, event } = &mut event {
            match event {
                Told::Loaded { id, charged, .. } => {
                    let load = self.loads.remove(&(*play, *id));
                    *charged = load.map_or(0.0, |load| self.line.end(load, now));
                }
                Told::NotReady { id } | Told::Resync { id, .. } | Told::Rejoin { id } => {
                    self.forget(*play, *id, now);
                }
                _ => {}
            }
        }
        loop {
            let look = Look {
                now,
                network: self.network,
                estimate: self.line.estimate(),
                answer: self.line.first_byte(),
            };
            let order = match &mut self.side {
                Side::Listener(session) => session.step(event, look),
                Side::Stream(viewer) => viewer.step(event, look),
            };
            let quality = match order {
                Order::Player { play, order: asked } => match asked {
                    Asked::Answered { ms } => {
                        self.line.answered(ms);
                        None
                    }
                    Asked::Sample {
                        bytes,
                        seconds,
                        was_idle,
                    } => {
                        self.line.sample(bytes, seconds, was_idle, now);
                        None
                    }
                    Asked::Slow(slow) => self.lower(&slow, now),
                    Asked::Load { id, .. } => {
                        self.forget(play, id, now);
                        self.loads.insert((play, id), self.line.begin(now));
                        return order;
                    }
                    Asked::Cancel { id } => {
                        self.forget(play, id, now);
                        return order;
                    }
                    _ => return order,
                },
                Order::Playing { is_playing: true } => {
                    self.line = Line::new(LINKS.clone());
                    self.line.set_network(&self.networks[self.network as usize]);
                    return order;
                }
                Order::Clear => {
                    self.loads.clear();
                    return order;
                }
                _ => return order,
            };
            event = Event::Player {
                play: 0,
                event: Told::Continue { quality },
            };
        }
    }

    fn forget(&mut self, play: u32, id: u64, now: f64) {
        if let Some(load) = self.loads.remove(&(play, id)) {
            self.line.cancel(load, now);
        }
    }

    fn lower(&self, slow: &Slow, now: f64) -> Option<Quality> {
        let level = slow.quality as usize;
        let picture = Picture {
            level,
            bottom: slow.min as usize,
            top: slow.max as usize,
            last_level: slow.last.map(|last| last as usize),
            bandwidths: slow.rates.map(|rate| rate.round() as i64),
            bytes: (slow.rates[level] / 8.0) as i64,
            elapsed_ms: slow.elapsed_ms,
            starvation: slow.buffered,
        };
        let lower = self.line.give_up(&picture, now)?;
        QUALITIES.get(lower).copied()
    }
}

fn network(id: u64, input: &[u8], _: &mut [u8]) -> bool {
    let joined = with(id, |live| {
        live.join(str::from_utf8(input).ok()?);
        Some(())
    });
    joined.is_some()
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let row = with(id, |live| {
        let (event, now) = read(words(input)?)?;
        let (order, keeps) = live.told(event, now);
        Some((row(order), live.side.is_done(), keeps))
    });
    row.is_some_and(|(row, is_last, keeps)| {
        write(
            output,
            [
                row.kind,
                row.id,
                row.level,
                row.channel.cast_unsigned(),
                row.timestamp.cast_unsigned(),
                row.value.cast_unsigned(),
                row.time.to_bits(),
                is_last.into(),
                keeps.into(),
            ],
        )
    })
}

fn quality(index: u64) -> Option<Quality> {
    QUALITIES.get(usize::try_from(index).ok()?).copied()
}

fn read(call: [u64; 9]) -> Option<(Event, f64)> {
    let [event, of, is_on, min, max, value, duration, time, now] = call;
    let (value, time, is_on) = (value.cast_signed(), f64::from_bits(time), is_on != 0);
    let (play, id) = ((of >> 32) as u32, of & u64::from(u32::MAX));
    let name = usize::try_from(of).ok()?;
    let told = |event| Event::Player { play, event };
    let event = match event {
        0 => told(Told::Continue { quality: None }),
        1 => Event::Joined,
        2 => Event::Stop,
        3 => told(Told::Name { place: name }),
        4 => told(Told::Channel {
            name,
            min: quality(min)?,
            max: quality(max)?,
        }),
        5 => told(Told::Channels),
        6 => Event::Mode {
            mode: *MODES.get(usize::try_from(value).ok()?)?,
            keeps: is_on,
        },
        7 => Event::Playback {
            seconds: time,
            is_playing: is_on,
        },
        8 => told(Told::Edge {
            reported_ms: is_on.then_some(value),
        }),
        9 => told(Told::Timer { id }),
        10 => told(Told::Speaker {
            name,
            channel: i32::try_from(value).ok()?,
        }),
        11 => told(Told::Loaded {
            id,
            bytes: value,
            charged: 0.0,
            audio_duration_ms: is_on.then_some(duration.cast_signed()),
        }),
        12 => told(Told::NotReady { id }),
        13 => told(Told::Resync {
            id,
            server_time: time,
        }),
        14 => told(Told::Rejoin { id }),
        15 => Event::Open,
        16 => Event::Rtc {
            is_connected: is_on,
        },
        17 => Event::Read {
            id: of,
            is_film: is_on,
            sound: (min != 0).then_some(time),
        },
        _ => return None,
    };
    Some((event, f64::from_bits(now)))
}

fn row(order: Order) -> Row {
    let new = |kind, id| Row {
        kind,
        id,
        ..Row::default()
    };
    match order {
        Order::Rest | Order::Keep => Row::default(),
        Order::Player { play, order } => asked(play, order),
        Order::Playing { is_playing } => new(12, is_playing.into()),
        Order::State(state) => Row {
            level: state.is_transitioning_from_broadcast_to_rtc.into(),
            ..new(13, state.is_connected.into())
        },
        Order::Clear => new(14, 0),
        Order::Read { id } => new(15, id),
        Order::Film {
            id,
            start_ms,
            end_ms,
            sound,
        } => Row {
            timestamp: start_ms,
            value: end_ms,
            time: sound,
            ..new(16, id)
        },
        Order::Show => new(17, 0),
        Order::Free { id } => new(18, id),
    }
}

fn asked(play: u32, order: Asked) -> Row {
    let new = |kind, id| Row {
        kind,
        id: u64::from(play) << 32 | id,
        ..Row::default()
    };
    let of = |row: Row, part: Part| Row {
        level: part.level.index() as u64,
        channel: part.channel.into(),
        timestamp: part.timestamp_ms,
        ..row
    };
    match order {
        Asked::Rest | Asked::Answered { .. } | Asked::Sample { .. } | Asked::Slow(_) => {
            Row::default()
        }
        Asked::AskEdge => new(1, EDGE),
        Asked::Load { id, part } => of(new(2, id), part),
        Asked::Wait { id, seconds } => Row {
            time: seconds,
            ..new(3, id)
        },
        Asked::Cancel { id } => new(4, id),
        Asked::Part { part, name } => Row {
            value: name.unwrap_or_default() as i64,
            ..of(new(5, 0), part)
        },
        Asked::Deliver => new(6, 0),
        Asked::Discard => new(7, 0),
        Asked::Play {
            timestamp_ms,
            host_time,
            offset_ms,
        } => Row {
            timestamp: timestamp_ms,
            value: offset_ms,
            time: host_time,
            ..new(8, 0)
        },
        Asked::Seek { position_ms } => Row {
            timestamp: position_ms,
            ..new(9, 0)
        },
        Asked::Rejoin => new(10, 0),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const WHOLE: f64 = 100.0;
    const KEEPS: u64 = 11;

    fn pack(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|word| word.to_ne_bytes()).collect()
    }

    fn opened(kind: u64, network_name: &str) -> u64 {
        let id = open(kind, &[]).id;
        assert!(network(id, network_name.as_bytes(), &mut []));
        id
    }

    fn told(id: u64, now: f64, [event, of, is_on, value]: [u64; 4]) -> Vec<[u64; 7]> {
        let seconds = (value as f64 / 1000.0).to_bits();
        let mut call = [event, of, is_on, 0, 2, value, 1000, seconds, now.to_bits()];
        let (mut orders, mut is_done) = (Vec::new(), false);
        loop {
            let mut order = [9; 72];
            assert!(step(id, &pack(&call), &mut order), "{call:?}");
            let order: [u64; 9] = words(&order).expect("nine words");
            let [.., is_last, keeps] = order;
            assert!(!is_done || order[0] == 0, "{order:?} after the last one");
            orders.extend((keeps == 1).then_some([KEEPS, 0, 0, 0, 0, 0, 0]));
            if order[0] == 0 {
                return orders;
            }
            is_done = is_last == 1;
            orders.push(*order.first_chunk().expect("seven words"));
            call = [0, 0, 0, 0, 0, 0, 0, 0, now.to_bits()];
        }
    }

    fn kinds(orders: &[[u64; 7]]) -> Vec<u64> {
        orders.iter().map(|order| order[0]).collect()
    }

    fn look(id: u64) -> (Option<f64>, f64, usize) {
        let look = |live: &mut Live| {
            Some((
                live.line.estimate(),
                live.line.first_byte(),
                live.loads.len(),
            ))
        };
        with(id, look).expect("a live broadcast")
    }

    #[test]
    fn the_app_is_told_what_to_do_one_order_at_a_time() {
        let id = opened(STREAM, "bridge orders");
        assert_eq!(told(id, WHOLE, [1, 0, 0, 0])[0][..2], [1, EDGE]);
        let loads = told(id, WHOLE, [8, EDGE, 1, 99_000]);
        assert_eq!(loads[0][..5], [2, 6, 6, 0, 97_000]);
        assert_eq!(loads[1][..5], [2, 7, 6, 0, 98_000]);
        assert_eq!(kinds(&told(id, 101.0, [11, 6, 1, 1234])), [11, 2]);
        let orders = told(id, 101.0, [11, 7, 1, 1234]);
        assert_eq!(kinds(&orders), [11, 9, 5, 15, 5, 15, 2]);
        assert_eq!(orders[1][4], 97_000);
        assert_eq!([orders[3][1], orders[5][1]], [1, 2]);
        assert_eq!(kinds(&told(id, 101.0, [2, 0, 0, 0])), [4, 4, 5, 5, 7]);
        assert_eq!(look(id).2, 0);
    }

    #[test]
    fn a_listener_names_its_channels_and_their_speakers() {
        let id = opened(LISTENER, "bridge speakers");
        for (event, name) in [(3, 0), (3, 1), (4, 1), (5, 0)] {
            told(id, WHOLE, [event, name, 0, 0]);
        }
        told(id, WHOLE, [6, 0, 0, 2]);
        told(id, WHOLE, [8, EDGE, 1, 100_000]);
        told(id, WHOLE, [10, 1, 0, 77]);
        let orders = told(id, WHOLE, [11, 6, 1, 1_000_000]);
        let video = orders.iter().find(|order| order[0] == 2 && order[2] == 3);
        let video = video.expect("a full video");
        assert_eq!(video[3], 77);
        for part in [7, video[1]] {
            told(id, WHOLE, [11, part, 1, 10]);
        }
        told(id, WHOLE, [10, 1, 0, 77]);
        let orders = told(id, WHOLE, [11, 8, 1, 10]);
        let given = orders.iter().find(|order| order[0] == 5 && order[2] == 3);
        assert_eq!(given.expect("the same video")[3..6], [77, video[4], 1]);
    }

    #[test]
    fn a_part_starts_when_the_one_before_it_ends() {
        let id = opened(LISTENER, "bridge times");
        told(id, WHOLE, [6, 0, 0, 2]);
        told(id, WHOLE, [8, EDGE, 1, 100_250]);
        let mut orders = told(id, 100.5, [11, 6, 1, 10]);
        orders.extend(told(id, 100.75, [11, 7, 1, 10]));
        let plays = orders.iter().filter(|order| order[0] == 8);
        let plays: Vec<_> = plays
            .map(|order| (order[4], order[5], f64::from_bits(order[6])))
            .collect();
        assert_eq!(plays, [(97_000, 250, 100.75), (98_000, 0, 101.5)]);
    }

    #[test]
    fn a_dropped_part_leaves_the_network() {
        for (answer, next) in [(13, 1), (14, 10)] {
            let id = opened(STREAM, "bridge dropped");
            told(id, WHOLE, [1, 0, 0, 0]);
            told(id, WHOLE, [8, EDGE, 1, 99_000]);
            assert_eq!(look(id).2, 2);
            assert_eq!(kinds(&told(id, 100.5, [answer, 6, 0, 0])), [4, next]);
            assert_eq!(look(id).2, 0);
        }
    }

    #[test]
    fn a_broadcast_measures_its_network() {
        let id = opened(STREAM, "bridge line");
        assert_eq!(look(id), (None, 0.1, 0));
        told(id, WHOLE, [1, 0, 0, 0]);
        told(id, WHOLE, [8, EDGE, 1, 99_000]);
        told(id, 100.5, [11, 7, 1, 50_000]);
        assert_eq!(look(id), (Some(800_000.0), 0.1, 2));
    }

    #[test]
    fn an_answer_without_a_part_is_the_wait_for_a_first_byte() {
        let id = opened(STREAM, "bridge wait");
        told(id, WHOLE, [1, 0, 0, 0]);
        told(id, WHOLE, [8, EDGE, 1, 97_250]);
        assert_eq!(kinds(&told(id, 100.04, [12, 6, 0, 0])), [3]);
        let (estimate, first_byte, loads) = look(id);
        assert_eq!((estimate, loads), (None, 1));
        assert!((first_byte - 0.04).abs() < 1e-9, "{first_byte}");
    }

    #[test]
    fn a_part_asked_twice_keeps_one_load() {
        let id = opened(LISTENER, "bridge twice");
        told(id, WHOLE, [3, 0, 0, 0]);
        for event in [4, 4, 5] {
            told(id, WHOLE, [event, 0, 0, 0]);
        }
        told(id, WHOLE, [6, 0, 0, 2]);
        told(id, WHOLE, [8, EDGE, 1, 100_000]);
        told(id, WHOLE, [10, 0, 0, 77]);
        let orders = told(id, WHOLE, [11, 6, 1, 10]);
        let parts: Vec<_> = orders.iter().filter(|order| order[0] == 2).collect();
        assert!(
            parts
                .iter()
                .enumerate()
                .any(|(place, part)| parts[..place].contains(part))
        );
        told(id, WHOLE, [2, 0, 0, 0]);
        assert_eq!(look(id).2, 0);
        let other = opened(STREAM, "bridge twice");
        let load = |now| with(other, |live: &mut Live| Some(live.line.begin(now))).expect("a load");
        let (first, second) = (load(150.0), load(150.5));
        let paid = |load, now| with(other, |live: &mut Live| Some(live.line.end(load, now)));
        assert_eq!(paid(first, 151.0), Some(1.0));
        assert_eq!(paid(second, 151.5), Some(0.5));
    }

    #[test]
    fn a_slow_part_gives_way_to_a_lower_quality() {
        let id = opened(STREAM, "bridge slow");
        let slow = |last| Slow {
            quality: Quality::Full,
            min: Quality::Thumbnail,
            max: Quality::Full,
            last,
            elapsed_ms: 600.0,
            buffered: 1.0,
            rates: [200_000.0, 600_000.0, 1_500_000.0],
        };
        let lower = |now| {
            let lower = |live: &mut Live| Some(live.lower(&slow(Some(Quality::Full)), now));
            with(id, lower).expect("a live broadcast")
        };
        assert_eq!(lower(3.0), None);
        let sample = |live: &mut Live| {
            live.line.sample(100_000, 2.0, false, 3.0);
            Some(())
        };
        with(id, sample).expect("a live broadcast");
        assert_eq!(look(id).0, Some(400_000.0));
        let whole_bytes = Slow {
            buffered: 3.85001,
            rates: [200_000.0, 600_000.0, 1_500_004.0],
            ..slow(None)
        };
        let kept = |live: &mut Live| Some(live.lower(&whole_bytes, 3.0));
        assert_eq!(with(id, kept), Some(None));
        assert_eq!(lower(3.0), Some(Quality::Thumbnail));
    }

    #[test]
    fn the_player_hears_which_quality_replaces_a_slow_part() {
        let id = opened(LISTENER, "bridge slow player");
        for event in [3, 4, 5] {
            told(id, WHOLE, [event, 0, 0, 0]);
        }
        told(id, WHOLE, [6, 0, 0, 2]);
        told(id, WHOLE, [8, EDGE, 1, 100_000]);
        told(id, WHOLE, [10, 0, 0, 77]);
        let orders = told(id, WHOLE, [11, 6, 1, 1_000_000]);
        let full = orders.iter().find(|order| order[0] == 2 && order[2] == 3);
        assert_eq!(full.expect("a full video")[1..5], [9, 3, 77, 99_000]);
        told(id, WHOLE, [11, 7, 1, 1_000_000]);
        let sample = |live: &mut Live| {
            live.line.sample(1_000_000, 20.0, false, WHOLE);
            Some(())
        };
        with(id, sample).expect("a live broadcast");
        let orders = told(id, 100.75, [9, 5, 0, 0]);
        assert_eq!(kinds(&orders), [4, 2, 3]);
        assert_eq!(orders[0][1], 9);
        assert_eq!(orders[1][1..5], [10, 1, 77, 99_000]);
        assert_eq!(look(id).2, 2);
    }

    #[test]
    fn only_a_stream_that_plays_is_watched() {
        for (is_playing, orders) in [(0, vec![]), (1, vec![3])] {
            let id = opened(STREAM, "bridge watch");
            told(id, WHOLE, [1, 0, 0, 0]);
            told(id, WHOLE, [8, EDGE, 1, 99_000]);
            for part in [6, 7] {
                told(id, WHOLE, [11, part, 1, 10]);
            }
            assert_eq!(kinds(&told(id, WHOLE, [7, 0, is_playing, 97_000])), orders);
        }
    }

    #[test]
    fn a_part_that_has_played_is_not_dropped_at_the_stop() {
        let id = opened(STREAM, "bridge position");
        told(id, WHOLE, [1, 0, 0, 0]);
        told(id, WHOLE, [8, EDGE, 1, 99_000]);
        for part in [6, 7] {
            told(id, WHOLE, [11, part, 1, 10]);
        }
        told(id, WHOLE, [7, 0, 0, 98_000]);
        let orders = told(id, WHOLE, [2, 0, 0, 0]);
        let parts = orders.iter().filter(|order| order[0] == 5);
        assert_eq!(parts.map(|part| part[4]).collect::<Vec<_>>(), [98_000]);
    }

    #[test]
    fn a_part_that_changed_its_network_is_no_sample() {
        for (home, name, estimate) in [
            ("bridge one", "bridge other", None),
            ("bridge home", "bridge home", Some(1_000_000.0)),
        ] {
            let id = opened(STREAM, home);
            told(id, WHOLE, [1, 0, 0, 0]);
            told(id, WHOLE, [8, EDGE, 1, 97_250]);
            assert!(network(id, name.as_bytes(), &mut []));
            told(id, 100.5, [11, 6, 1, 50_000]);
            assert_eq!(look(id).0, estimate);
        }
    }

    #[test]
    fn a_play_is_told_first_and_the_state_last() {
        let id = opened(0, "bridge plays");
        assert_eq!(told(id, WHOLE, [15, 0, 0, 0])[0][..2], [3, 0]);
        let orders = told(id, WHOLE, [6, 0, 0, 2]);
        assert_eq!(kinds(&orders), [12, 1, 13]);
        assert_eq!(orders[0][1], 1);
        assert_eq!(orders[2][1..3], [0, 0]);
        let orders = told(id, WHOLE, [9, 0, 0, 0]);
        assert_eq!(kinds(&orders), [13, 3]);
        assert_eq!(orders[0][1..3], [1, 0]);
        assert_eq!(f64::from_bits(orders[1][6]), 0.5);
        told(id, WHOLE, [8, EDGE, 1, 100_000]);
        let orders = told(id, WHOLE, [6, 0, 1, 1]);
        assert_eq!(orders, [[13, 1, 1, 0, 0, 0, 0]]);
        let orders = told(id, WHOLE, [16, 0, 1, 0]);
        assert_eq!(kinds(&orders), [12, 4, 4, 14, 13]);
        assert_eq!(orders[0][1], 0);
        assert_eq!(orders[4][1..3], [1, 0]);
        let orders = told(id, WHOLE, [16, 0, 0, 0]);
        assert_eq!(orders, [[13, 0, 0, 0, 0, 0, 0]]);
        assert_eq!(kinds(&told(id, WHOLE, [2, 0, 0, 0])), [4]);
    }

    #[test]
    fn the_id_says_which_play_it_belongs_to() {
        let id = opened(LISTENER, "bridge numbers");
        told(id, WHOLE, [6, 0, 0, 2]);
        told(id, WHOLE, [8, EDGE, 1, 100_000]);
        told(id, WHOLE, [6, 0, 0, 0]);
        let second = |of| 1 << 32 | of;
        assert_eq!(told(id, WHOLE, [6, 0, 0, 2])[1][..2], [1, second(EDGE)]);
        assert_eq!(told(id, WHOLE, [8, EDGE, 1, 100_000]), [[0; 7]; 0]);
        let loads = told(id, WHOLE, [8, second(EDGE), 1, 100_000]);
        assert_eq!(loads[0][..2], [2, second(6)]);
        assert_eq!(told(id, WHOLE, [11, 6, 1, 10]), [[0; 7]; 0]);
        assert_eq!(look(id).2, 2);
        let orders = told(id, WHOLE, [11, second(6), 1, 10]);
        assert_eq!(orders[0][0], 11);
        assert!(orders.iter().any(|order| order[0] == 2));
        assert_eq!(look(id).2, 2);
    }

    #[test]
    fn a_new_play_forgets_the_wait_for_a_first_byte_and_the_loads_before_it() {
        let id = opened(LISTENER, "bridge again");
        told(id, WHOLE, [6, 0, 0, 2]);
        told(id, WHOLE, [8, EDGE, 1, 98_250]);
        told(id, 100.04, [12, 6, 0, 0]);
        assert!((look(id).1 - 0.04).abs() < 1e-9);
        let forgotten = |live: &mut Live| live.loads.insert((0, 99), live.line.begin(WHOLE));
        assert!(with(id, |live| Some(forgotten(live))).is_some());
        told(id, 101.0, [6, 0, 0, 0]);
        assert_eq!(look(id).2, 0);
        told(id, 101.0, [6, 0, 0, 2]);
        assert_eq!(look(id).1, 0.1);
        let measured = |live: &mut Live| {
            live.line.sample(100_000, 1.0, false, 101.0);
            live.line.estimate()
        };
        assert_eq!(with(id, measured), Some(800_000.0));
        assert_eq!(look(opened(LISTENER, "bridge again")).0, Some(800_000.0));
    }

    #[test]
    fn a_film_comes_with_its_times_and_goes_with_its_number() {
        let id = opened(1, "bridge films");
        told(id, WHOLE, [1, 0, 0, 0]);
        told(id, WHOLE, [8, EDGE, 1, 99_000]);
        for part in 6..=8 {
            told(id, WHOLE, [11, part, 1, 10]);
        }
        let read = |of: u64, is_film: u64, sound: Option<f64>| {
            let has_sound = sound.is_some().into();
            let sound = sound.unwrap_or_default().to_bits();
            let call = [17, of, is_film, has_sound, 0, 0, 0, sound, WHOLE.to_bits()];
            let mut order = [9; 72];
            assert!(step(id, &pack(&call), &mut order));
            let mut orders = vec![words(&order[..56]).expect("seven words")];
            orders.extend(told(id, WHOLE, [0, 0, 0, 0]));
            orders
        };
        let film =
            |of: u64, start: u64, sound: f64| [16, of, 0, 0, start, start + 1000, sound.to_bits()];
        let show = [17, 0, 0, 0, 0, 0, 0];
        assert_eq!(read(1, 1, Some(1.02)), [film(1, 97_000, 97.0), show]);
        assert_eq!(
            read(2, 1, None),
            [film(1, 97_000, 97.0), film(2, 98_000, 98.02), show]
        );
        assert_eq!(read(3, 1, None)[2], film(3, 99_000, 99.0));
        assert_eq!(read(4, 1, None), [[18, 4, 0, 0, 0, 0, 0]]);
        assert_eq!(read(4, 0, None), [[0; 7]]);
        let orders = told(id, WHOLE, [7, 0, 0, 99_001]);
        assert_eq!(orders.last(), Some(&[18, 1, 0, 0, 0, 0, 0]));
        assert!(orders.contains(&film(2, 98_000, 98.02)));
        let freed = told(id, WHOLE, [2, 0, 0, 0]);
        let freed = freed.iter().filter(|order| order[0] == 18);
        assert_eq!(freed.map(|order| order[1]).collect::<Vec<_>>(), [3, 2]);
    }

    #[test]
    fn the_last_numbers_are_numbers_like_the_others() {
        let times = [
            0.0,
            -1.0,
            1e300,
            f64::MIN,
            f64::MAX,
            f64::INFINITY,
            f64::NAN,
        ]
        .map(f64::to_bits);
        let values = [0, 1, i64::MIN, i64::MAX].map(i64::cast_unsigned);
        let lives = [LISTENER, STREAM].into_iter().flat_map(|kind| {
            let times = times.iter().flat_map(|time| times.map(|now| (*time, now)));
            times.flat_map(move |times| values.map(|value| (kind, times, value)))
        });
        for (kind, (time, now), value) in lives {
            let id = opened(kind, "bridge last numbers");
            let hears = |mut call: [u64; 9]| {
                for _ in 0..1000 {
                    let mut order = [0; 72];
                    if !step(id, &pack(&call), &mut order) || order[..8] == [0; 8] {
                        return;
                    }
                    call = [0, 0, 0, 0, 0, 0, 0, 0, call[8]];
                }
                panic!("orders without an end");
            };
            hears([1, 0, 0, 0, 0, 0, 0, 0, WHOLE.to_bits()]);
            hears([6, 0, 0, 0, 0, 2, 0, 0, WHOLE.to_bits()]);
            hears([8, EDGE, 1, 0, 0, 99_000, 0, 0, WHOLE.to_bits()]);
            let events = (0..=18).filter(|event| *event != 2);
            for (event, of) in
                events.flat_map(|event| [0, EDGE, 6, 7, u64::MAX].map(|of| (event, of)))
            {
                for (is_on, limit) in [(1, 2), (0, 0), (u64::MAX, u64::MAX)] {
                    hears([event, of, is_on, limit, limit, value, !value, time, now]);
                }
            }
            hears([2, 0, 0, 0, 0, 0, 0, 0, now]);
            assert_eq!(look(id).2, 0);
        }
    }

    #[test]
    fn a_wrong_call_is_refused() {
        let (id, mut order) = (opened(STREAM, "bridge wrong"), [0; 72]);
        let call = |event, min| pack(&[event, 0, 1, min, 0, 0, 0, 0, 0]);
        assert!(!step(id, &call(18, 0), &mut order));
        assert!(!step(id, &call(4, 3), &mut order));
        assert!(!step(id, &call(1, 0)[8..], &mut order));
        assert!(!step(id, &call(1, 0), &mut order[8..]));
        assert!(!step(0, &call(1, 0), &mut order));
        assert!(!network(id, &[0xff], &mut []));
        assert!(step(id, &call(1, 0), &mut order));
        assert_eq!(open(2, &[]).id, 0);
        let mode = |value| pack(&[6, 0, 0, 0, 0, value, 0, 0, 0]);
        assert!(!step(id, &mode(3), &mut order));
        assert!(!step(id, &mode(u64::MAX), &mut order));
        assert!(step(id, &mode(2), &mut order));
    }
}
