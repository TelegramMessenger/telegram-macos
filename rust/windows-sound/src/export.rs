#![allow(unsafe_code)]

use crate::follow::follow;
use crate::stream::{Stream, held};
use crate::system::{Device, Watch, default_id};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};

static STREAMS: Mutex<BTreeMap<u32, Arc<Stream<Device>>>> = Mutex::new(BTreeMap::new());
static WATCHES: Mutex<BTreeMap<u32, Arc<Watch>>> = Mutex::new(BTreeMap::new());
static LAST: AtomicU32 = AtomicU32::new(0);

fn stream(id: u32) -> Option<Arc<Stream<Device>>> {
    held(&STREAMS).get(&id).cloned()
}

#[unsafe(no_mangle)]
pub extern "C" fn telegram_windows_sound_open(rate: u32, channels: u32) -> u32 {
    let Some(opened) = Stream::new(rate as usize, channels as usize, || Device::open(rate, channels)) else {
        return 0;
    };
    let id = LAST.fetch_add(1, Ordering::Relaxed) + 1;
    held(&STREAMS).insert(id, Arc::new(opened));
    id
}

#[unsafe(no_mangle)]
pub extern "C" fn telegram_windows_sound_prepare(id: u32) -> bool {
    stream(id).is_some_and(|stream| stream.prepare())
}

#[unsafe(no_mangle)]
pub extern "C" fn telegram_windows_sound_need(id: u32, speed: f64, gain: f32) -> usize {
    stream(id).map_or(0, |stream| stream.need(speed, gain))
}

fn write(id: u64, input: &[u8], _: &mut [u8]) -> bool {
    u32::try_from(id).ok().and_then(stream).is_some_and(|stream| stream.write(input))
}

loom_bridge::border! {
    fill telegram_windows_sound_write = write;
}

#[unsafe(no_mangle)]
pub extern "C" fn telegram_windows_sound_reset(id: u32) {
    if let Some(stream) = stream(id) {
        stream.reset();
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn telegram_windows_sound_interrupt(id: u32) {
    if let Some(stream) = stream(id) {
        stream.interrupt();
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn telegram_windows_sound_close(id: u32) {
    let closing = held(&STREAMS).remove(&id);
    if let Some(stream) = closing {
        stream.close();
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn telegram_windows_sound_watch(id: u32, changed: Option<extern "C" fn(u32)>) -> bool {
    let (Some(changed), Some(watch)) = (changed, Watch::open()) else {
        return false;
    };
    let watch = Arc::new(watch);
    let first = default_id();
    held(&WATCHES).insert(id, Arc::clone(&watch));
    let started = std::thread::Builder::new()
        .name("telegram-default-output".into())
        .spawn(move || follow(first, || watch.changed(), default_id, || changed(id)))
        .is_ok();
    if !started {
        held(&WATCHES).remove(&id);
    }
    started
}

#[unsafe(no_mangle)]
pub extern "C" fn telegram_windows_sound_unwatch(id: u32) {
    if let Some(watch) = held(&WATCHES).remove(&id) {
        watch.cancel();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_unknown_stream_is_harmless() {
        assert!(!telegram_windows_sound_prepare(u32::MAX));
        assert_eq!(telegram_windows_sound_need(u32::MAX, 1.0, 1.0), 0);
        assert!(!write(u64::MAX, &[], &mut []));
        telegram_windows_sound_reset(u32::MAX);
        telegram_windows_sound_interrupt(u32::MAX);
        telegram_windows_sound_close(u32::MAX);
        telegram_windows_sound_unwatch(u32::MAX);
        assert_eq!(telegram_windows_sound_open(0, 2), 0);
    }
}
