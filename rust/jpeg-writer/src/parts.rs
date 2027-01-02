use std::sync::{LazyLock, Mutex};
use std::thread::{Builder, Scope};

const MOST_THREADS: usize = 4;
static AVAILABLE: LazyLock<usize> = LazyLock::new(|| std::thread::available_parallelism().map_or(1, usize::from));

pub(crate) fn threads_for(enough_for: usize, asked: usize) -> usize {
    match asked {
        0 if enough_for <= 1 => enough_for,
        0 => enough_for.min(MOST_THREADS).min(*AVAILABLE),
        count => count,
    }
}

pub(crate) fn share<T: Send>(threads: usize, parts: impl ExactSizeIterator<Item = T> + Send, run: impl Fn(T) + Sync) {
    let helpers = threads.min(parts.len()).saturating_sub(1);
    if helpers == 0 {
        return parts.for_each(run);
    }
    let parts = Mutex::new(parts);
    let work = || {
        while let Some(part) = parts.lock().ok().and_then(|mut parts| parts.next()) {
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
mod tests {
    use super::share;
    use crate::encode_on;
    use std::cell::Cell;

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

    #[test]
    fn an_export_is_the_same_when_the_system_refuses_threads() {
        let pixels: Vec<u8> = (0..519 * 263 * 4).map(|at| (at * 7 / 13) as u8).collect();
        let write = |threads| encode_on(519, 263, &pixels, 0.9, None, threads);
        let expected = write(1);
        assert!(expected.is_some());
        for given in [0, 1, 3, usize::MAX] {
            GRANTED.with(|left| left.set(given));
            assert!(write(8) == expected, "{given} threads");
        }
    }

    #[test]
    #[should_panic]
    fn a_thread_that_fails_ends_the_work() {
        share(4, 0..64, |part| assert_ne!(part, 9));
    }
}
