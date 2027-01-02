use crate::{
    avatar_video::{words, write},
    hls_playback::LINKS,
};
use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::{collections::BTreeMap, sync::Mutex};
use telegram_broadcast_timeline::{
    Format, Handoff, Mode, Quality, Stream,
    player::{EDGE, Event, Look, Order, Part, Player, Slow},
};
use telegram_hls_playback::{Line, Load, Picture};

border! {
    answer telegram_broadcast_open = open;
}
border! {
    fill telegram_broadcast_network = network;
    fill telegram_broadcast_step = step;
    fill telegram_broadcast_offset = offset;
    fill telegram_broadcast_handoff = handoff;
}

const QUALITIES: [Quality; 3] = [Quality::Thumbnail, Quality::Medium, Quality::Full];

const CLOCK: u64 = 0;
const LISTENER: u64 = 1;
const STREAM: u64 = 2;

const TICK: u8 = 0;
const MODE: u8 = 1;
const RTC: u8 = 2;
const STOP: u8 = 3;

const MODES: [Mode; 3] = [Mode::None, Mode::Rtc, Mode::Broadcast];

#[derive(Default)]
struct Broadcast {
    stream: Stream,
    handoff: Handoff,
}

struct Live {
    player: Player,
    line: Line,
    networks: Vec<String>,
    network: u64,
    loads: BTreeMap<u64, Load>,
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
    let live = |format| keep(|_| 0, || Some(Mutex::new(Live::new(format))));
    match kind {
        CLOCK => keep(|_| 0, || Some(Mutex::new(Broadcast::default()))),
        LISTENER => live(Format::Listener),
        STREAM => live(Format::Unified),
        _ => keep(|_| 0, || None::<Mutex<Live>>),
    }
}

fn with<T: Send + 'static, R>(id: u64, work: impl FnOnce(&mut T) -> Option<R>) -> Option<R> {
    let kept = find::<Mutex<T>>(id)?;
    let mut kept = kept.lock().ok()?;
    work(&mut kept)
}

impl Live {
    fn new(format: Format) -> Self {
        Self {
            player: Player::new(format),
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

    fn told(&mut self, mut event: Event, now: f64) -> Order {
        match &mut event {
            Event::Loaded { id, charged, .. } => {
                let load = self.loads.remove(id);
                *charged = load.map_or(0.0, |load| self.line.end(load, now));
            }
            Event::NotReady { id } | Event::Resync { id, .. } | Event::Rejoin { id } => {
                self.forget(*id, now);
            }
            _ => {}
        }
        loop {
            let look = Look {
                now,
                network: self.network,
                estimate: self.line.estimate(),
                answer: self.line.first_byte(),
            };
            let mut quality = None;
            match self.player.step(event, look) {
                Order::Answered { ms } => self.line.answered(ms),
                Order::Sample {
                    bytes,
                    seconds,
                    was_idle,
                } => self.line.sample(bytes, seconds, was_idle, now),
                Order::Slow(slow) => quality = self.lower(&slow, now),
                order => {
                    if let Order::Load { id, .. } | Order::Cancel { id } = order {
                        self.forget(id, now);
                    }
                    if let Order::Load { id, .. } = order {
                        self.loads.insert(id, self.line.begin(now));
                    }
                    return order;
                }
            }
            event = Event::Continue { quality };
        }
    }

    fn forget(&mut self, id: u64, now: f64) {
        if let Some(load) = self.loads.remove(&id) {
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
    let joined = with(id, |live: &mut Live| {
        live.join(str::from_utf8(input).ok()?);
        Some(())
    });
    joined.is_some()
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let row = with(id, |live: &mut Live| {
        let (event, now) = read(words(input)?)?;
        Some(row(live.told(event, now)))
    });
    row.is_some_and(|row| {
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
            ],
        )
    })
}

fn quality(index: u64) -> Option<Quality> {
    QUALITIES.get(usize::try_from(index).ok()?).copied()
}

fn read(call: [u64; 9]) -> Option<(Event, f64)> {
    let [event, id, is_on, min, max, value, duration, time, now] = call;
    let (value, time, is_on) = (value.cast_signed(), f64::from_bits(time), is_on != 0);
    let name = usize::try_from(id).ok()?;
    let event = match event {
        0 => Event::Continue { quality: None },
        1 => Event::Start,
        2 => Event::Stop,
        3 => Event::Name { place: name },
        4 => Event::Channel {
            name,
            min: quality(min)?,
            max: quality(max)?,
        },
        5 => Event::Channels,
        6 => Event::Rejoined,
        7 => Event::Playback {
            position_ms: value,
            is_playing: is_on,
        },
        8 => Event::Edge {
            reported_ms: is_on.then_some(value),
        },
        9 => Event::Timer { id },
        10 => Event::Speaker {
            name,
            channel: i32::try_from(value).ok()?,
        },
        11 => Event::Loaded {
            id,
            bytes: value,
            charged: 0.0,
            audio_duration_ms: is_on.then_some(duration.cast_signed()),
        },
        12 => Event::NotReady { id },
        13 => Event::Resync {
            id,
            server_time: time,
        },
        14 => Event::Rejoin { id },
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
    let of = |kind, id, part: Part| Row {
        level: part.level.index() as u64,
        channel: part.channel.into(),
        timestamp: part.timestamp_ms,
        ..new(kind, id)
    };
    match order {
        Order::Rest | Order::Answered { .. } | Order::Sample { .. } | Order::Slow(_) => {
            Row::default()
        }
        Order::AskEdge => new(1, EDGE),
        Order::Load { id, part } => of(2, id, part),
        Order::Wait { id, seconds } => Row {
            time: seconds,
            ..new(3, id)
        },
        Order::Cancel { id } => new(4, id),
        Order::Part { part, name } => of(5, name.unwrap_or_default() as u64, part),
        Order::Deliver => new(6, 0),
        Order::Discard => new(7, 0),
        Order::Play {
            timestamp_ms,
            host_time,
            offset_ms,
        } => Row {
            timestamp: timestamp_ms,
            value: offset_ms,
            time: host_time,
            ..new(8, 0)
        },
        Order::Seek { position_ms } => Row {
            timestamp: position_ms,
            ..new(9, 0)
        },
        Order::Rejoin => new(10, 0),
    }
}

fn offset(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let offset = with(id, |Broadcast { stream, .. }: &mut Broadcast| {
        let [timestamp, duration, has_audio] = words(input)?;
        let duration = (has_audio != 0).then_some(f64::from_bits(duration));
        Some(stream.offset(timestamp.cast_signed(), duration))
    });
    offset.is_some_and(|offset| write(output, [offset.to_bits()]))
}

fn handoff(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let changes = with(id, |Broadcast { handoff, .. }: &mut Broadcast| {
        let &[step, value, keeps] = input else {
            return None;
        };
        Some(match step {
            TICK => handoff.tick(),
            MODE => handoff.set_mode(*MODES.get(usize::from(value))?, keeps != 0),
            RTC => handoff.set_rtc_connected(value != 0),
            STOP => handoff.stop(),
            _ => return None,
        })
    });
    let (Some(changes), Ok(output)) = (changes, <&mut [u8; 6]>::try_from(output)) else {
        return false;
    };
    let state = changes.state.unwrap_or_default();
    *output = [
        changes.playing.is_some().into(),
        changes.playing.unwrap_or_default().into(),
        changes.state.is_some().into(),
        state.is_connected.into(),
        state.is_transitioning_from_broadcast_to_rtc.into(),
        state.mode as u8,
    ];
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    const WHOLE: f64 = 100.0;

    fn pack(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|word| word.to_ne_bytes()).collect()
    }

    fn opened(kind: u64, network_name: &str) -> u64 {
        let id = open(kind, &[]).id;
        assert!(network(id, network_name.as_bytes(), &mut []));
        id
    }

    fn told(id: u64, now: f64, [event, of, is_on, value]: [u64; 4]) -> Vec<[u64; 7]> {
        let mut call = [event, of, is_on, 0, 2, value, 1000, 0, now.to_bits()];
        let mut orders = Vec::new();
        loop {
            let mut order = [9; 56];
            assert!(step(id, &pack(&call), &mut order), "{call:?}");
            let order: [u64; 7] = words(&order).expect("seven words");
            if order[0] == 0 {
                return orders;
            }
            orders.push(order);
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
        assert_eq!(kinds(&told(id, 101.0, [11, 6, 1, 1234])), [2]);
        let orders = told(id, 101.0, [11, 7, 1, 1234]);
        assert_eq!(kinds(&orders), [9, 5, 6, 5, 6, 2]);
        assert_eq!(orders[0][4], 97_000);
        assert_eq!(kinds(&told(id, 101.0, [2, 0, 0, 0])), [4, 4, 5, 5, 7]);
        assert_eq!(look(id).2, 0);
    }

    #[test]
    fn a_listener_names_its_channels_and_their_speakers() {
        let id = opened(LISTENER, "bridge speakers");
        for event in [3, 4, 5, 1] {
            told(id, WHOLE, [event, 0, 0, 0]);
        }
        told(id, WHOLE, [8, EDGE, 1, 100_000]);
        told(id, WHOLE, [10, 0, 0, 77]);
        let orders = told(id, WHOLE, [11, 6, 1, 1_000_000]);
        let video = orders.iter().find(|order| order[0] == 2 && order[2] == 3);
        assert_eq!(video.expect("a full video")[3], 77);
    }

    #[test]
    fn a_part_starts_when_the_one_before_it_ends() {
        let id = opened(LISTENER, "bridge times");
        told(id, WHOLE, [1, 0, 0, 0]);
        told(id, WHOLE, [8, EDGE, 1, 100_000]);
        let mut orders = told(id, 100.5, [11, 6, 1, 10]);
        orders.extend(told(id, 100.75, [11, 7, 1, 10]));
        let plays = orders.iter().filter(|order| order[0] == 8);
        let plays: Vec<_> = plays
            .map(|order| (order[4], f64::from_bits(order[6])))
            .collect();
        assert_eq!(plays, [(97_000, 100.5), (98_000, 101.5)]);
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
        for event in [4, 4, 5, 1] {
            told(id, WHOLE, [event, 0, 0, 0]);
        }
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
        for event in [3, 4, 5, 1] {
            told(id, WHOLE, [event, 0, 0, 0]);
        }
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
    fn every_step_of_the_handoff_says_what_changed() {
        let id = open(CLOCK, &[]).id;
        for (call, expected) in [
            ([1, 2, 0], [1, 1, 1, 0, 0, 2]),
            ([0, 0, 0], [0, 0, 1, 1, 0, 2]),
            ([0, 0, 0], [0; 6]),
            ([1, 1, 1], [0, 0, 1, 1, 1, 1]),
            ([2, 1, 0], [1, 0, 1, 1, 0, 1]),
            ([2, 1, 0], [0; 6]),
            ([1, 2, 0], [1, 1, 1, 0, 0, 2]),
            ([3, 0, 0], [1, 0, 0, 0, 0, 0]),
            ([1, 1, 0], [0; 6]),
        ] {
            let mut changes = [9; 6];
            assert!(handoff(id, &call, &mut changes), "{call:?}");
            assert_eq!(changes, expected, "{call:?}");
        }
    }

    #[test]
    fn a_wrong_call_is_refused() {
        let (id, mut order) = (opened(STREAM, "bridge wrong"), [0; 56]);
        let call = |event, min| pack(&[event, 0, 1, min, 0, 0, 0, 0, 0]);
        assert!(!step(id, &call(15, 0), &mut order));
        assert!(!step(id, &call(4, 3), &mut order));
        assert!(!step(id, &call(1, 0)[8..], &mut order));
        assert!(!step(id, &call(1, 0), &mut order[8..]));
        assert!(!step(0, &call(1, 0), &mut order));
        assert!(!network(id, &[0xff], &mut []));
        assert!(step(id, &call(1, 0), &mut order));
        assert_eq!(open(3, &[]).id, 0);
        let clock = open(CLOCK, &[]).id;
        assert!(!step(clock, &call(1, 0), &mut order));
        assert!(!network(clock, b"wifi", &mut []));
        assert!(!handoff(clock, &[1, 3, 0], &mut [0; 6]));
        assert!(!handoff(clock, &[4, 0, 0], &mut [0; 6]));
        assert!(!handoff(id, &[0, 0, 0], &mut [0; 6]));
    }
}
