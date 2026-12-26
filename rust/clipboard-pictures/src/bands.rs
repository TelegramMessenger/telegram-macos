use std::sync::{Mutex, PoisonError};
use std::thread::{Builder, available_parallelism, scope};

const BAND_BYTES: usize = 1 << 18;
const WORTH_A_THREAD: usize = 1 << 22;
const MOST_THREADS: usize = 4;

pub fn paint_bands(output: &mut [u8], row_bytes: usize, work: usize, paint: impl Fn(usize, &mut [u8]) + Sync) {
    let threads = match work / WORTH_A_THREAD {
        0 | 1 => 1,
        threads => threads.min(MOST_THREADS).min(available_parallelism().map_or(1, usize::from)),
    };
    let rows = (output.len() / row_bytes).div_ceil(work.div_ceil(BAND_BYTES));
    let bands = Mutex::new(output.chunks_mut(rows * row_bytes).enumerate());
    let paint_all = || {
        loop {
            let next = bands.lock().unwrap_or_else(PoisonError::into_inner).next();
            let Some((index, band)) = next else { return };
            paint(index * rows, band);
        }
    };
    scope(|scope| {
        for _ in 1..threads {
            let _ = Builder::new().spawn_scoped(scope, paint_all);
        }
        paint_all();
    });
}
