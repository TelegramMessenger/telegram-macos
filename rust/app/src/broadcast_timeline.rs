use crate::avatar_video::{words, write};
use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::{iter::repeat, sync::Mutex};
use telegram_broadcast_timeline::{
    BitrateKey, Entry, Event, Format, Handoff, LevelBitrates, Listener, Mode, Quality, Stream,
    edge_ms, live_sync_position_ms, part_timestamp, target_latency_ms,
};

border! {
    answer telegram_broadcast_open = open;
}
border! {
    fill telegram_broadcast_list = list;
    fill telegram_broadcast_step = step;
    fill telegram_broadcast_bitrate = bitrate;
    fill telegram_broadcast_live = live;
    fill telegram_broadcast_offset = offset;
    fill telegram_broadcast_handoff = handoff;
}

const LEVELS: [BitrateKey; 7] = [
    BitrateKey::Audio,
    BitrateKey::Video(Quality::Thumbnail),
    BitrateKey::Video(Quality::Medium),
    BitrateKey::Video(Quality::Full),
    BitrateKey::Unified(Quality::Thumbnail),
    BitrateKey::Unified(Quality::Medium),
    BitrateKey::Unified(Quality::Full),
];
const LOOK: u64 = 0;
const APPEND: u64 = 1;
const BEGIN: u64 = 2;
const OBSERVE: u64 = 3;

const EVENTS: u64 = 0;
const QUEUE: u64 = 1;
const REMOVAL: u64 = 2;

const NOTHING: u64 = 0;
const ANNOUNCE: u64 = 1;
const PLAY: u64 = 2;
const PLAY_ANNOUNCED: u64 = 3;
const STALL: u64 = 4;
const HELD: u64 = 5;
const ENTRY: usize = 32;

const TICK: u8 = 0;
const MODE: u8 = 1;
const RTC: u8 = 2;
const STOP: u8 = 3;

const MODES: [Mode; 3] = [Mode::None, Mode::Rtc, Mode::Broadcast];

struct Broadcast {
    listener: Listener,
    levels: LevelBitrates,
    stream: Stream,
    handoff: Handoff,
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let [start, resume] = words(input)?.map(u64::cast_signed);
            Some(Mutex::new(Broadcast {
                listener: Listener::new(start, resume),
                levels: LevelBitrates::new(),
                stream: Stream::default(),
                handoff: Handoff::new(),
            }))
        },
    )
}

fn with<T>(id: u64, work: impl FnOnce(&mut Broadcast) -> Option<T>) -> Option<T> {
    let broadcast = find::<Mutex<Broadcast>>(id)?;
    let mut broadcast = broadcast.lock().ok()?;
    work(&mut broadcast)
}

fn level(index: u64) -> Option<BitrateKey> {
    LEVELS.get(usize::try_from(index).ok()?).copied()
}

fn room(listener: &Listener) -> usize {
    2 * listener.queued().count() + 2
}

fn list(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (entries, []) = output.as_chunks_mut::<ENTRY>() else {
        return false;
    };
    let listed = with(id, |Broadcast { listener, .. }| {
        let [list, time] = words(input)?;
        if entries.len() < room(listener) {
            return None;
        }
        let listed: Vec<[u64; 4]> = match list {
            EVENTS => {
                let events = listener.advance(f64::from_bits(time));
                events.into_iter().map(event).collect()
            }
            QUEUE => {
                let queued = listener.queued();
                queued.map(|entry| held(entry.timestamp_ms)).collect()
            }
            REMOVAL => listener.remove_all().into_iter().map(held).collect(),
            _ => return None,
        };
        Some(listed)
    });
    let Some(listed) = listed else {
        return false;
    };
    let listed = listed.into_iter().chain(repeat([NOTHING, 0, 0, 0]));
    for (entry, words) in entries.iter_mut().zip(listed) {
        entry.copy_from_slice(words.map(u64::to_ne_bytes).as_flattened());
    }
    true
}

fn held(timestamp_ms: i64) -> [u64; 4] {
    [HELD, timestamp_ms.cast_unsigned(), 0, 0]
}

fn event(event: Event) -> [u64; 4] {
    let (kind, timestamp_ms, offset_ms, host_time) = match event {
        Event::Announce {
            timestamp_ms,
            host_time,
        } => (ANNOUNCE, timestamp_ms, 0, host_time),
        Event::Play {
            timestamp_ms,
            host_time,
            offset_ms,
            announced,
        } => {
            let kind = if announced { PLAY_ANNOUNCED } else { PLAY };
            (kind, timestamp_ms, offset_ms, host_time)
        }
        Event::Stall { host_time } => (STALL, 0, 0, host_time),
    };
    [
        kind,
        timestamp_ms.cast_unsigned(),
        offset_ms.cast_unsigned(),
        host_time.to_bits(),
    ]
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(call) = words(input) else {
        return false;
    };
    let [
        step,
        timestamp,
        duration,
        flags,
        time,
        level_index,
        byte_count,
        offset,
    ] = call;
    let time = f64::from_bits(time);
    let playhead = with(
        id,
        |Broadcast {
             listener, levels, ..
         }| {
            match step {
                LOOK => {}
                APPEND => listener.append(Entry {
                    timestamp_ms: timestamp.cast_signed(),
                    audio_duration_ms: (flags & 1 != 0).then_some(duration.cast_signed()),
                    has_video: flags & 2 != 0,
                    ready_time: time,
                }),
                BEGIN => listener.first_offset_ms = offset.cast_signed(),
                OBSERVE => levels.observe(level(level_index)?, byte_count.cast_signed()),
                _ => return None,
            }
            let (position, wake) = (listener.position_ms(time), listener.next_wake_time());
            Some([
                listener.buffered_ahead_ms(time).cast_unsigned(),
                position.unwrap_or(0).cast_unsigned(),
                wake.unwrap_or(0.0).to_bits(),
                u64::from(position.is_some()) | u64::from(wake.is_some()) << 1,
                u64::try_from(room(listener)).ok()?,
            ])
        },
    );
    playhead.is_some_and(|playhead| write(output, playhead))
}

fn bitrate(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let bitrate = with(id, |Broadcast { levels, .. }| {
        let [index] = words(input)?;
        Some(levels.bits_per_second(level(index)?))
    });
    bitrate.is_some_and(|bitrate| write(output, [bitrate.to_bits()]))
}

fn live(is_stream: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([reported, stalls, window, count, increase]) = words(input) else {
        return false;
    };
    let format = if is_stream != 0 {
        Format::Unified
    } else {
        Format::Listener
    };
    let edge = edge_ms(format, reported.cast_signed());
    let latency = target_latency_ms(
        f64::from_bits(count),
        stalls.cast_signed(),
        f64::from_bits(increase),
    );
    let position = live_sync_position_ms(edge, latency, window.cast_signed());
    write(
        output,
        [edge, position, part_timestamp(position)].map(i64::cast_unsigned),
    )
}

fn offset(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let offset = with(id, |Broadcast { stream, .. }| {
        let [timestamp, duration, has_audio] = words(input)?;
        let duration = (has_audio != 0).then_some(f64::from_bits(duration));
        Some(stream.offset(timestamp.cast_signed(), duration))
    });
    offset.is_some_and(|offset| write(output, [offset.to_bits()]))
}

fn handoff(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let changes = with(id, |Broadcast { handoff, .. }| {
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

    fn pack(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|word| word.to_ne_bytes()).collect()
    }

    fn opened() -> u64 {
        open(0, &pack(&[1000, 2000])).id
    }

    fn listed(id: u64, list_kind: u64, time: f64) -> Vec<[u64; 4]> {
        let [.., room] = stepped(id, [0; 8]);
        let mut entries = vec![[9; ENTRY]; usize::try_from(room).expect("a small room")];
        let query = pack(&[list_kind, time.to_bits()]);
        assert!(list(id, &query, entries.as_flattened_mut()));
        let mut entries = entries
            .iter()
            .map(|entry| words(entry).expect("four words"))
            .collect::<Vec<[u64; 4]>>();
        let count = entries
            .iter()
            .take_while(|entry| entry[0] != NOTHING)
            .count();
        assert!(entries[count..].iter().all(|entry| *entry == [0; 4]));
        entries.truncate(count);
        entries
    }

    fn timestamps(id: u64, list_kind: u64) -> Vec<u64> {
        let entries = listed(id, list_kind, 0.0);
        assert!(entries.iter().all(|entry| entry[0] == HELD));
        entries.iter().map(|entry| entry[1]).collect()
    }

    fn stepped(id: u64, call: [u64; 8]) -> [u64; 5] {
        let mut playhead = [0; 40];
        assert!(step(id, &pack(&call), &mut playhead));
        words(&playhead).expect("five words")
    }

    #[test]
    fn the_app_reads_the_queue_that_the_clock_plays_from() {
        let id = opened();
        for timestamp in [5000, 6000, 7000] {
            stepped(
                id,
                [APPEND, timestamp, 1000, 3, 10.0_f64.to_bits(), 0, 0, 0],
            );
        }
        assert_eq!(timestamps(id, QUEUE), [5000, 6000, 7000]);
        let (start, next) = (10.0_f64.to_bits(), 11.0_f64.to_bits());
        assert_eq!(
            listed(id, EVENTS, 10.0),
            [[PLAY, 5000, 0, start], [ANNOUNCE, 6000, 0, next]]
        );
        assert_eq!(timestamps(id, QUEUE), [6000, 7000]);
        assert_eq!(
            stepped(id, [LOOK, 0, 0, 0, 10.25_f64.to_bits(), 0, 0, 0]),
            [2750, 5250, next, 3, 6]
        );
        assert_eq!(timestamps(id, REMOVAL), [5000, 6000, 7000]);
        for list_kind in [EVENTS, QUEUE, REMOVAL] {
            assert!(listed(id, list_kind, 0.0).is_empty());
        }
        assert_eq!(stepped(id, [0; 8]), [0, 0, 0, 0, 2]);
    }

    #[test]
    fn a_long_wait_plays_everything_and_fits_the_room() {
        let id = opened();
        for timestamp in [5000, 6000, 7000] {
            stepped(id, [APPEND, timestamp, 1000, 3, 0, 0, 0, 0]);
        }
        let kinds = |time| {
            let events = listed(id, EVENTS, time);
            events.iter().map(|event| event[0]).collect::<Vec<_>>()
        };
        assert_eq!(kinds(0.0), [PLAY, ANNOUNCE]);
        assert_eq!(
            kinds(60.0),
            [PLAY_ANNOUNCED, ANNOUNCE, PLAY_ANNOUNCED, STALL]
        );
    }

    #[test]
    fn a_list_without_room_is_refused_and_nothing_is_lost() {
        let id = opened();
        for timestamp in [5000, 6000, 7000] {
            stepped(id, [APPEND, timestamp, 1000, 3, 0, 0, 0, 0]);
        }
        for list_kind in [EVENTS, QUEUE, REMOVAL] {
            let mut short = [0; 7 * ENTRY];
            assert!(!list(id, &pack(&[list_kind, 0]), &mut short));
            assert_eq!(timestamps(id, QUEUE), [5000, 6000, 7000]);
        }
        assert!(!list(id, &pack(&[3, 0]), &mut [0; 8 * ENTRY]));
        assert!(!list(id, &pack(&[QUEUE, 0]), &mut [0; 8 * ENTRY + 8]));
    }

    #[test]
    fn level_byte_count_and_offset_are_independent_of_segment_times() {
        let id = opened();
        stepped(id, [OBSERVE, 5000, 1000, 0, 0, 2, 1234, 0]);
        let mut rate = [0; 8];
        assert!(bitrate(id, &pack(&[2]), &mut rate));
        assert_eq!(f64::from_ne_bytes(rate), 9872.0);

        stepped(id, [BEGIN, 5000, 1000, 0, 0, 0, 0, 250]);
        for timestamp in [5000, 6000] {
            stepped(id, [APPEND, timestamp, 1000, 3, 0, 0, 0, 0]);
        }
        assert_eq!(listed(id, EVENTS, 0.0)[0], [PLAY, 5000, 250, 0]);
    }

    #[test]
    fn every_step_of_the_handoff_says_what_changed() {
        let id = opened();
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
        let (id, mut playhead) = (opened(), [0; 40]);
        assert!(!step(id, &pack(&[4, 0, 0, 0, 0, 0, 0, 0]), &mut playhead));
        assert!(!step(
            id,
            &pack(&[OBSERVE, 0, 0, 0, 0, 7, 0, 0]),
            &mut playhead
        ));
        assert!(!step(id, &pack(&[0; 5]), &mut playhead));
        assert!(!step(0, &pack(&[0; 8]), &mut playhead));
        assert!(!step(id, &pack(&[0; 8]), &mut playhead[..32]));
        assert!(!bitrate(id, &pack(&[7]), &mut [0; 8]));
        assert!(!handoff(id, &[1, 3, 0], &mut [0; 6]));
        assert!(!handoff(id, &[4, 0, 0], &mut [0; 6]));
    }
}
