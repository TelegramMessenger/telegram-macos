use crate::photo_editing::{words, write_words};
use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::sync::Mutex;
use telegram_broadcast_timeline::{
    Entry, Event, Format, Handoff, LevelBitrates, Listener, Mode, Placed, edge_ms,
    live_sync_position_ms, part_timestamp, target_latency_ms,
};

border! {
    answer telegram_broadcast_open = open;
}
border! {
    fill telegram_broadcast_step = step;
    fill telegram_broadcast_observe = observe;
    fill telegram_broadcast_live = live;
    fill telegram_broadcast_offset = offset;
    fill telegram_broadcast_handoff = handoff;
}

struct Player {
    timeline: Listener,
    levels: LevelBitrates,
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let [start, resume] = words(input)?.map(u64::cast_signed);
            Some(Mutex::new(Player {
                timeline: Listener::new(start, resume),
                levels: LevelBitrates::default(),
            }))
        },
    )
}

fn with(id: u64, work: impl FnOnce(&mut Player) -> bool) -> bool {
    find::<Mutex<Player>>(id)
        .is_some_and(|player| player.lock().is_ok_and(|mut player| work(&mut player)))
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([step, timestamp, duration, flags, time]) = words(input) else {
        return false;
    };
    let (timestamp_ms, time) = (timestamp.cast_signed(), f64::from_bits(time));
    with(id, |Player { timeline, .. }| {
        let mut event = None;
        match step {
            1 => timeline.append(Entry {
                timestamp_ms,
                audio_duration_ms: (flags & 1 != 0).then_some(duration.cast_signed()),
                has_video: flags & 2 != 0,
                ready_time: time,
            }),
            2 => event = timeline.next_event(time),
            3 => timeline.first_offset_ms = timestamp_ms,
            4 => timeline.clear(),
            _ => return false,
        }
        write_words(output, &state(timeline, event))
    })
}

fn state(timeline: &Listener, event: Option<Event>) -> [u64; 11] {
    let (kind, timestamp, offset, host_time) = match event {
        None => (0, 0, 0, 0.0),
        Some(Event::Announce {
            timestamp_ms,
            host_time,
        }) => (1, timestamp_ms, 0, host_time),
        Some(Event::Play {
            timestamp_ms,
            host_time,
            offset_ms,
            announced,
        }) => (
            if announced { 3 } else { 2 },
            timestamp_ms,
            offset_ms,
            host_time,
        ),
        Some(Event::Stall { host_time }) => (4, 0, 0, host_time),
    };
    let (playing, head) = (timeline.playing(), timeline.playhead());
    [
        kind,
        timestamp.cast_unsigned(),
        offset.cast_unsigned(),
        host_time.to_bits(),
        playing.unwrap_or(0).cast_unsigned(),
        head.start_time.to_bits(),
        timeline.next_wake_time().unwrap_or(0.0).to_bits(),
        head.position_ms.unwrap_or(0).cast_unsigned(),
        head.left_ms.cast_unsigned(),
        head.waiting_ms.cast_unsigned(),
        u64::from(playing.is_some()) | u64::from(head.position_ms.is_some()) << 1,
    ]
}

fn observe(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    with(id, |Player { levels, .. }| {
        let is_read = input.is_empty()
            || words(input).is_some_and(|[level, bytes]| {
                usize::try_from(level).is_ok_and(|level| levels.observe(level, bytes.cast_signed()))
            });
        is_read && write_words(output, &levels.bits_per_second().map(f64::to_bits))
    })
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
    write_words(
        output,
        &[edge, position, part_timestamp(position)].map(i64::cast_unsigned),
    )
}

fn offset(timestamp: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([last, offset, duration, has_audio]) = words(input) else {
        return false;
    };
    let last = Placed {
        timestamp_ms: last.cast_signed(),
        offset: f64::from_bits(offset),
        audio_duration: (has_audio != 0).then_some(f64::from_bits(duration)),
    };
    write_words(
        output,
        &[last.next_offset(timestamp.cast_signed()).to_bits()],
    )
}

fn mode(value: u8) -> Option<Mode> {
    [Mode::None, Mode::Rtc, Mode::Broadcast]
        .get(usize::from(value))
        .copied()
}

fn handoff(step: u64, input: &[u8], output: &mut [u8]) -> bool {
    let changed = || {
        let &[current, kept, broadcast, rtc, stopped, playing, ..] = input else {
            return None;
        };
        let mut handoff = Handoff {
            mode: mode(current)?,
            is_kept: kept != 0,
            is_broadcast_connected: broadcast != 0,
            is_rtc_connected: rtc != 0,
            is_stopped: stopped != 0,
            is_playing: playing != 0,
        };
        let [kind, value, keeps, ..] = step.to_le_bytes();
        let is_updated = match kind {
            0 => handoff.set_mode(mode(value)?, keeps != 0),
            1 => handoff.set_rtc_connected(value != 0),
            2 => handoff.tick(),
            3 => handoff.stop(),
            _ => return None,
        };
        let network = handoff.network();
        Some([
            handoff.mode as u8,
            handoff.is_kept.into(),
            handoff.is_broadcast_connected.into(),
            handoff.is_rtc_connected.into(),
            handoff.is_stopped.into(),
            handoff.is_playing.into(),
            network.is_connected.into(),
            network.is_transitioning_from_broadcast_to_rtc.into(),
            is_updated.into(),
            handoff.is_tick_due().into(),
        ])
    };
    let Some(bytes) = changed() else { return false };
    let Ok(output) = <&mut [u8; 10]>::try_from(output) else {
        return false;
    };
    *output = bytes;
    true
}
