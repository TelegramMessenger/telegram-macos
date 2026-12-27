use std::error::Error;
use std::fs;
use std::io::{Write, stdout};

use telegram_broadcast_timeline::{BitrateKey, Changes, Handoff, LevelBitrates, Mode, NetworkState, Quality};

const MODES: [Mode; 3] = [Mode::None, Mode::Rtc, Mode::Broadcast];
const QUALITIES: [Quality; 3] = [Quality::Thumbnail, Quality::Medium, Quality::Full];

fn state(state: NetworkState) -> String {
    let [connected, transitioning] = [state.is_connected, state.is_transitioning_from_broadcast_to_rtc].map(u8::from);
    format!("s{connected}{transitioning}{}", state.mode as u8)
}

fn changes(changes: Changes) -> String {
    let playing = changes.playing.map_or(String::new(), |playing| format!("p{}", u8::from(playing)));
    playing + &changes.state.map_or(String::new(), state)
}

fn main() -> Result<(), Box<dyn Error>> {
    let path = std::env::args().nth(1).ok_or("handoff FILE")?;
    let mut output = stdout().lock();
    let (mut handoff, mut levels) = (Handoff::new(), LevelBitrates::new());
    for line in fs::read_to_string(path)?.lines() {
        let mut words = line.split(' ');
        let operation = words.next().ok_or("no operation")?;
        let a: usize = words.next().ok_or("no value")?.parse()?;
        let b: i64 = words.next().ok_or("no value")?.parse()?;
        let answer = match operation {
            "new" => {
                (handoff, levels) = (Handoff::new(), LevelBitrates::new());
                String::new()
            }
            "mode" => changes(handoff.set_mode(MODES[a], b != 0)),
            "rtc" => changes(handoff.set_rtc_connected(a != 0)),
            "tick" => changes(handoff.tick()),
            "stop" => changes(handoff.stop()),
            _ => {
                let key = match a {
                    0 => BitrateKey::Audio,
                    1..=3 => BitrateKey::Video(QUALITIES[a - 1]),
                    _ => BitrateKey::Unified(QUALITIES[a - 4]),
                };
                levels.observe(key, b);
                let [video, unified] = [true, false].map(|video| levels.by_quality(video));
                let all = [levels.bits_per_second(key)].into_iter().chain(video).chain(unified);
                all.map(|bits| format!("{:x} ", bits.to_bits())).collect()
            }
        };
        let playing = u8::from(handoff.is_broadcast_playing());
        writeln!(output, "{answer} {playing} {}", state(handoff.network_state()))?;
    }
    Ok(())
}
