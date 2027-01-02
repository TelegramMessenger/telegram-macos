use crate::{
    recovery::{Pause, Recovery, Step},
    stops::Crashes,
};
use std::sync::Mutex;

#[derive(Default)]
struct State {
    recovery: Recovery,
    pause: Pause,
    crashes: Crashes<Vec<u8>>,
}

#[derive(Default)]
pub struct Guard(Mutex<State>);

fn time(bytes: &[u8]) -> Option<f64> {
    Some(f64::from_bits(u64::from_le_bytes(bytes.try_into().ok()?)))
}

impl Guard {
    pub fn run(&self, request: &[u8]) -> Option<Vec<u8>> {
        let (&operation, rest) = request.split_first()?;
        let mut state = self.0.lock().ok()?;
        Some(match operation {
            1 => {
                let (&flags, rest) = rest.split_first()?;
                let (now, reason) = rest.split_at_checked(8)?;
                let reason = std::str::from_utf8(reason).ok()?;
                if flags > 7 || (flags & 1 == 0 && !reason.is_empty()) {
                    return None;
                }
                let reason = (flags & 1 != 0).then_some(reason);
                let step = state.recovery.step(reason, flags & 2 != 0, flags & 4 != 0, time(now)?);
                let step = match step {
                    Step::Wait => 0,
                    Step::Restart => 1,
                    Step::Suspend => 2,
                    Step::Crash => 3,
                };
                vec![step, state.recovery.count() as u8]
            }
            2 => {
                let allowed = state.recovery.restart(time(rest)?);
                vec![u8::from(allowed), state.recovery.count() as u8]
            }
            3 => state.recovery.suspend(time(rest)?).to_bits().to_le_bytes().into(),
            4 if rest.is_empty() => {
                state.recovery.resume();
                Vec::new()
            }
            5 => {
                state.pause.trip(time(rest)?);
                state.pause.length.to_bits().to_le_bytes().into()
            }
            6 => vec![u8::from(state.pause.active(time(rest)?))],
            7 => (state.crashes.record(rest.to_vec()) as u32).to_le_bytes().into(),
            8 => {
                state.crashes.reset(&rest.to_vec());
                Vec::new()
            }
            9 => vec![u8::from(state.crashes.reached_limit(&rest.to_vec()))],
            _ => return None,
        })
    }
}
