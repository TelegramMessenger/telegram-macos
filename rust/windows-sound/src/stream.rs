use std::sync::{Mutex, MutexGuard, PoisonError};
use telegram_sound_speed::SoundSpeed;

const SLOTS: usize = 4;
const STALL_WAITS: u32 = 10;
const RELEASE_TRIES: u32 = 100;
const CLOSE_TRIES: u32 = 20;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Woken {
    Stop,
    Done,
    Timeout,
    Failed,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Released {
    Yes,
    Playing,
    No,
}

#[cfg_attr(not(any(windows, test)), allow(dead_code))]
pub fn released(status: u32) -> Released {
    match status {
        0 | 2 | 5 | 6 => Released::Yes,
        33 => Released::Playing,
        _ => Released::No,
    }
}

pub trait Driver {
    type Block;
    fn block(&self, bytes: usize) -> Option<Self::Block>;
    fn done(&self, block: &Self::Block) -> bool;
    fn write(&self, block: &mut Self::Block, pcm: &[u8]) -> bool;
    fn reset(&self);
    fn release(&self, block: &mut Self::Block) -> Released;
    fn close(&self) -> Released;
    fn set_stopped(&self, stopped: bool);
    fn wait(&self, milliseconds: u32) -> Woken;
    fn nap(&self);
}

pub fn held<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Voice {
    sound: SoundSpeed,
    speed: f64,
    gain: f32,
    pcm: Vec<u8>,
}

struct Slot<B> {
    block: B,
    in_flight: bool,
}

struct Queue<B> {
    slots: Vec<Slot<B>>,
    next: usize,
}

#[derive(Default)]
struct State {
    interrupted: bool,
    closed: bool,
}

pub struct Stream<D: Driver> {
    driver: D,
    state: Mutex<State>,
    voice: Mutex<Voice>,
    queue: Mutex<Queue<D::Block>>,
}

impl<D: Driver> Stream<D> {
    pub fn new(rate: usize, channels: usize, open: impl FnOnce() -> Option<D>) -> Option<Self> {
        let sound = SoundSpeed::new(rate, channels)?;
        let bytes = (rate / 50).max(256) * channels * 2;
        let stream = Self {
            driver: open()?,
            state: Mutex::default(),
            voice: Mutex::new(Voice { sound, speed: 1.0, gain: 1.0, pcm: vec![0; bytes] }),
            queue: Mutex::new(Queue { slots: Vec::with_capacity(SLOTS), next: 0 }),
        };
        for _ in 0..SLOTS {
            let Some(block) = stream.driver.block(bytes) else {
                stream.close();
                return None;
            };
            held(&stream.queue).slots.push(Slot { block, in_flight: false });
        }
        Some(stream)
    }

    pub fn prepare(&self) -> bool {
        let mut queue = held(&self.queue);
        let mut state = held(&self.state);
        if state.closed {
            return false;
        }
        state.interrupted = false;
        self.driver.set_stopped(false);
        for slot in &mut queue.slots {
            slot.in_flight &= !self.driver.done(&slot.block);
        }
        true
    }

    pub fn need(&self, speed: f64, gain: f32) -> usize {
        let mut voice = held(&self.voice);
        (voice.speed, voice.gain) = (speed, gain);
        voice.sound.input_len(voice.pcm.len(), speed)
    }

    pub fn write(&self, input: &[u8]) -> bool {
        let mut voice = held(&self.voice);
        let Voice { sound, speed, gain, pcm } = &mut *voice;
        sound.render(input, pcm, *speed, *gain);
        let mut queue = held(&self.queue);
        let Some(index) = self.free(&mut queue) else {
            return false;
        };
        let state = held(&self.state);
        if state.interrupted || state.closed || !self.driver.write(&mut queue.slots[index].block, pcm) {
            return false;
        }
        queue.slots[index].in_flight = true;
        queue.next = (index + 1) % SLOTS;
        true
    }

    fn blocked(&self) -> bool {
        let state = held(&self.state);
        state.interrupted || state.closed
    }

    fn free(&self, queue: &mut Queue<D::Block>) -> Option<usize> {
        let mut stalls = 0;
        while stalls < STALL_WAITS && !self.blocked() {
            for offset in 0..SLOTS {
                let index = (queue.next + offset) % SLOTS;
                let slot = &mut queue.slots[index];
                if !slot.in_flight || self.driver.done(&slot.block) {
                    slot.in_flight = false;
                    return Some(index);
                }
            }
            match self.driver.wait(500) {
                Woken::Done => {}
                Woken::Timeout => stalls += 1,
                Woken::Stop | Woken::Failed => return None,
            }
        }
        None
    }

    pub fn reset(&self) {
        held(&self.voice).sound.reset();
    }

    pub fn interrupt(&self) {
        let mut state = held(&self.state);
        state.interrupted = true;
        self.driver.set_stopped(true);
        self.driver.reset();
    }

    pub fn close(&self) {
        {
            let mut state = held(&self.state);
            (state.interrupted, state.closed) = (true, true);
            self.driver.set_stopped(true);
        }
        self.driver.reset();
        let mut all = true;
        for slot in &mut held(&self.queue).slots {
            all &= self.retried(RELEASE_TRIES, || self.driver.release(&mut slot.block));
        }
        if all {
            self.retried(CLOSE_TRIES, || self.driver.close());
        }
    }

    fn retried(&self, tries: u32, mut attempt: impl FnMut() -> Released) -> bool {
        for _ in 0..tries {
            match attempt() {
                Released::Yes => return true,
                Released::Playing => self.driver.nap(),
                Released::No => break,
            }
        }
        false
    }
}

#[cfg(test)]
mod tests;
