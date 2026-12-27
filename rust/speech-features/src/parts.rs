use std::sync::{Mutex, PoisonError};
use std::thread::{Builder, Scope};

const MOST_THREADS: usize = 8;

pub(crate) fn share<T: Send>(parts: impl ExactSizeIterator<Item = T> + Send, run: impl Fn(T) + Sync) {
    let helpers = match parts.len() {
        0 | 1 => 0,
        many => many.min(std::thread::available_parallelism().map_or(1, usize::from)).min(MOST_THREADS) - 1,
    };
    let parts = Mutex::new(parts);
    let next = || parts.lock().unwrap_or_else(PoisonError::into_inner).next();
    let work = || {
        while let Some(part) = next() {
            run(part);
        }
    };
    std::thread::scope(|scope| {
        let _ = (0..helpers).try_for_each(|_| start(scope, work));
        work();
    });
}

fn start<'scope>(scope: &'scope Scope<'scope, '_>, work: impl FnOnce() + Send + 'scope) -> std::io::Result<()> {
    #[cfg(test)]
    if !tests::granted() {
        return Err(std::io::ErrorKind::WouldBlock.into());
    }
    Builder::new().spawn_scoped(scope, work).map(drop)
}

#[cfg(test)]
pub(crate) mod tests {
    use std::cell::Cell;
    use std::sync::atomic::{AtomicUsize, Ordering};

    thread_local! {
        static GRANTED: Cell<usize> = const { Cell::new(usize::MAX) };
    }

    pub(super) fn granted() -> bool {
        GRANTED.with(|left| {
            let allowed = left.get() > 0;
            left.set(left.get().saturating_sub(1));
            allowed
        })
    }

    pub(crate) fn with_threads<T>(count: usize, run: impl FnOnce() -> T) -> T {
        GRANTED.with(|left| left.set(count));
        let result = run();
        GRANTED.with(|left| left.set(usize::MAX));
        result
    }

    #[test]
    fn every_part_runs_once_whenever_the_system_refuses() {
        for given in [0, 1, 3, 7, usize::MAX] {
            let runs: Vec<AtomicUsize> = (0..20).map(|_| AtomicUsize::new(0)).collect();
            with_threads(given, || super::share(runs.iter(), |run| _ = run.fetch_add(1, Ordering::Relaxed)));
            assert!(runs.iter().all(|run| run.load(Ordering::Relaxed) == 1), "{given} threads");
        }
    }
}
