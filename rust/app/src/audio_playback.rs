use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_audio_playback::playback::Playback;
use telegram_audio_playback::wire::{OP_OPEN_PLAYBACK, OP_STEP_PLAYBACK, decode_open, step_playback};

pub(crate) fn run(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let Some((&op, rest)) = input.split_first() else {
        return bytes(|| None);
    };
    match op {
        OP_OPEN_PLAYBACK => keep(
            |_: &Mutex<Playback>| 0,
            || (id == 0).then(|| decode_open(rest).map(Mutex::new)).flatten(),
        ),
        OP_STEP_PLAYBACK => bytes(|| {
            let kept = find::<Mutex<Playback>>(id)?;
            let mut playback = kept.lock().unwrap_or_else(PoisonError::into_inner);
            step_playback(&mut playback, rest)
        }),
        _ => bytes(|| None),
    }
}
