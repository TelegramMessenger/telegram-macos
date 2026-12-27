use crate::bzip2::{Block, Bzip2Decoder};
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};
use std::thread;

const MAGIC: u64 = 0x3141_5926_5359;
const WORTH_THREADS: usize = 16 << 20;
const MOST_THREADS: usize = 4;
const MOST_STARTS: usize = 1 << 16;

pub(crate) fn threads(output: usize) -> usize {
    if output < WORTH_THREADS {
        return 0;
    }
    match thread::available_parallelism().map_or(1, usize::from) {
        1 => 0,
        many => many.min(MOST_THREADS),
    }
}

enum Job {
    Waiting,
    Running,
    Done(Option<Block>),
    Passed,
}

struct State {
    jobs: Vec<Job>,
    front: usize,
    stopped: bool,
}

pub(crate) struct Ahead<'a> {
    bytes: &'a [u8],
    starts: Vec<usize>,
    window: usize,
    state: Mutex<State>,
    changed: Condvar,
}

impl<'a> Ahead<'a> {
    fn new(bytes: &'a [u8], threads: usize) -> Option<Self> {
        let starts = starts(bytes);
        (starts.len() > 1).then(|| Self {
            bytes,
            window: 2 * threads,
            state: Mutex::new(State {
                jobs: starts.iter().map(|_| Job::Waiting).collect(),
                front: 0,
                stopped: false,
            }),
            starts,
            changed: Condvar::new(),
        })
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn wait<'b>(&self, state: MutexGuard<'b, State>) -> MutexGuard<'b, State> {
        self.changed
            .wait(state)
            .unwrap_or_else(PoisonError::into_inner)
    }

    pub(crate) fn take(&self, start: usize) -> Option<Block> {
        let index = self.starts.binary_search(&start).ok()?;
        let mut state = self.lock();
        let front = state.front;
        if index < front {
            return None;
        }
        for job in &mut state.jobs[front..index] {
            *job = Job::Passed;
        }
        state.front = index + 1;
        while matches!(state.jobs[index], Job::Running) {
            state = self.wait(state);
        }
        let job = std::mem::replace(&mut state.jobs[index], Job::Passed);
        drop(state);
        self.changed.notify_all();
        match job {
            Job::Done(block) => block,
            _ => None,
        }
    }

    fn work(&self) {
        let Ok(mut decoder) = Bzip2Decoder::new(self.bytes) else {
            return;
        };
        let mut state = self.lock();
        while !state.stopped && state.front < state.jobs.len() {
            let end = state.jobs.len().min(state.front + self.window);
            let next = (state.front..end).find(|&index| matches!(state.jobs[index], Job::Waiting));
            let Some(index) = next else {
                state = self.wait(state);
                continue;
            };
            state.jobs[index] = Job::Running;
            drop(state);
            let mut running = Running {
                ahead: self,
                index,
                block: None,
            };
            running.block = decoder.block_at(self.starts[index]);
            drop(running);
            state = self.lock();
        }
    }
}

struct Running<'a, 'b> {
    ahead: &'a Ahead<'b>,
    index: usize,
    block: Option<Block>,
}

impl Drop for Running<'_, '_> {
    fn drop(&mut self) {
        let mut state = self.ahead.lock();
        if matches!(state.jobs[self.index], Job::Running) {
            state.jobs[self.index] = Job::Done(self.block.take());
        }
        drop(state);
        self.ahead.changed.notify_all();
    }
}

struct Stop<'a, 'b>(&'a Ahead<'b>);

impl Drop for Stop<'_, '_> {
    fn drop(&mut self) {
        self.0.lock().stopped = true;
        self.0.changed.notify_all();
    }
}

pub(crate) fn with<T>(
    bytes: Option<&[u8]>,
    threads: usize,
    helpers: usize,
    read: impl FnOnce(Option<&Ahead>) -> T,
) -> T {
    let ahead = bytes
        .filter(|_| threads > 0)
        .and_then(|bytes| Ahead::new(bytes, threads));
    let Some(ahead) = ahead else {
        return read(None);
    };
    thread::scope(|scope| {
        let _stop = Stop(&ahead);
        for _ in 0..helpers.min(ahead.starts.len()) {
            let helper = thread::Builder::new().spawn_scoped(scope, || ahead.work());
            if helper.is_err() {
                break;
            }
        }
        read(Some(&ahead))
    })
}

fn starts(bytes: &[u8]) -> Vec<usize> {
    let mut shifts = [0_u8; 256];
    for shift in 0..8 {
        shifts[(MAGIC >> (32 + shift)) as usize & 0xff] |= 1 << shift;
    }
    let mut starts = Vec::new();
    for (place, &second) in bytes.iter().skip(1).enumerate() {
        let mut found = shifts[usize::from(second)];
        while found != 0 {
            let shift = found.trailing_zeros();
            found &= found - 1;
            let rest = &bytes[place..];
            let mut word = [0; 8];
            let length = rest.len().min(8);
            word[..length].copy_from_slice(&rest[..length]);
            if (u64::from_be_bytes(word) << shift) >> 16 == MAGIC {
                starts.push(place * 8 + shift as usize);
                if starts.len() == MOST_STARTS {
                    return starts;
                }
            }
        }
    }
    starts
}

#[cfg(test)]
mod tests {
    use super::*;

    const BLOCKS: &str = "425a6831314159265359031a3915001be501003f8020005086004d540d309409a25026c9409c2502749409e2502612813e6282b24ca6b20634722a0037ca02007f004000a10c009aa81a61281344a04d9281384a04e92813c4a04c25027cc50564994d678f1538ac0059520400fe008001014a81a10c0624914d24914da4914e24914ea4914f24914c49229f177245385090e999d855";

    fn blocks() -> Vec<u8> {
        (0..BLOCKS.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&BLOCKS[i..i + 2], 16).unwrap())
            .collect()
    }

    fn read(bytes: &[u8], helpers: usize, size: usize) -> (Vec<u8>, bool) {
        with(Some(bytes), 4, helpers, |ahead| {
            let mut decoder = Bzip2Decoder::new(bytes).unwrap();
            decoder.ahead = ahead;
            let mut output = vec![0; size];
            for part in output.chunks_mut(1000) {
                if decoder.read_exact(part).is_err() {
                    return (output, false);
                }
            }
            (output, decoder.finish().is_ok())
        })
    }

    #[test]
    fn every_block_is_found() {
        let bytes = blocks();
        let found = starts(&bytes);
        assert_eq!(found.len(), 3);
        assert_eq!(found[0], 32);
    }

    #[test]
    fn a_block_read_ahead_ends_where_the_next_begins() {
        let bytes = blocks();
        let found = starts(&bytes);
        let mut decoder = Bzip2Decoder::new(&bytes).unwrap();
        assert_eq!(
            decoder.block_at(found[0]).map(|block| block.end),
            Some(found[1])
        );
        assert_eq!(
            decoder.block_at(found[1]).map(|block| block.end),
            Some(found[2])
        );
        assert!(decoder.block_at(found[2] + 1).is_none());
    }

    #[test]
    fn a_helper_that_panics_leaves_its_block_to_the_reader() {
        let bytes = blocks();
        let ahead = Ahead::new(&bytes, 4).unwrap();
        ahead.lock().jobs[0] = Job::Running;
        thread::scope(|scope| {
            let helper = scope.spawn(|| {
                let _running = Running {
                    ahead: &ahead,
                    index: 0,
                    block: None,
                };
                panic!("helper");
            });
            assert!(ahead.take(ahead.starts[0]).is_none());
            assert!(helper.join().is_err());
        });
    }

    #[test]
    fn only_so_many_starts_are_kept() {
        let bytes = [0x31, 0x41, 0x59, 0x26, 0x53, 0x59].repeat(MOST_STARTS + 9);
        assert_eq!(starts(&bytes).len(), MOST_STARTS);
        let mut many = b"BZh9".to_vec();
        many.extend(bytes);
        assert_eq!(read(&many, 3, 1000), read(&many, 0, 1000));
    }

    #[test]
    fn the_same_with_no_helper_and_many() {
        let text = b"abcdefg".repeat(40000);
        for helpers in [0, 1, 3, 8] {
            for _ in 0..20 {
                assert_eq!(read(&blocks(), helpers, text.len()), (text.clone(), true));
            }
        }
    }

    #[test]
    fn damage_reads_as_without_helpers() {
        let whole = blocks();
        for bit in (32..whole.len() * 8).step_by(5) {
            let mut damaged = whole.clone();
            damaged[bit / 8] ^= 0x80 >> (bit % 8);
            assert_eq!(
                read(&damaged, 3, 280_000),
                read(&damaged, 0, 280_000),
                "{bit}"
            );
        }
        for length in 4..whole.len() {
            assert_eq!(
                read(&whole[..length], 3, 280_000),
                read(&whole[..length], 0, 280_000),
                "{length}"
            );
        }
    }
}
