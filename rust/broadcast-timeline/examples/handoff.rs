use std::error::Error;
use std::fs;
use std::io::{Write, stdout};

use telegram_broadcast_timeline::{Handoff, LevelBitrates, Mode, NetworkState};

const MODES: [Mode; 3] = [Mode::None, Mode::Rtc, Mode::Broadcast];

fn state(state: NetworkState) -> String {
    let [connected, transitioning] = [state.is_connected, state.is_transitioning_from_broadcast_to_rtc].map(u8::from);
    format!("s{connected}{transitioning}{}", state.mode as u8)
}

fn main() -> Result<(), Box<dyn Error>> {
    let path = std::env::args().nth(1).ok_or("handoff FILE")?;
    let mut output = stdout().lock();
    let (mut handoff, mut levels) = (Handoff::default(), LevelBitrates::default());
    let mut shown = NetworkState::default();
    for line in fs::read_to_string(path)?.lines() {
        let mut words = line.split(' ');
        let operation = words.next().ok_or("no operation")?;
        let a: usize = words.next().ok_or("no value")?.parse()?;
        let b: i64 = words.next().ok_or("no value")?.parse()?;
        if operation == "new" {
            (handoff, levels) = (Handoff::default(), LevelBitrates::default());
            shown = NetworkState::default();
        }
        let before = handoff;
        let mut answer = String::new();
        let is_updated = match operation {
            "new" => false,
            "mode" => handoff.set_mode(MODES[a], b != 0),
            "rtc" => handoff.set_rtc_connected(a != 0),
            "tick" => handoff.tick(),
            "stop" => handoff.stop(),
            _ => {
                levels.observe(a, b);
                let all = levels.bits_per_second();
                answer = [all[a]].iter().chain(&all[1..]).map(|bits| format!("{:x} ", bits.to_bits())).collect();
                false
            }
        };
        if handoff.is_playing != before.is_playing {
            answer += if handoff.is_playing { "p1" } else { "p0" };
        }
        if is_updated && handoff.network() != shown {
            shown = handoff.network();
            answer += &state(shown);
        }
        writeln!(output, "{answer} {} {}", u8::from(handoff.is_playing), state(shown))?;
    }
    Ok(())
}
