use std::sync::Mutex;
use std::thread::{Builder, Scope, ScopedJoinHandle, available_parallelism};

const MOST_THREADS: usize = 8;
const WORTH_A_THREAD: usize = 128;

pub fn count(tiles: usize) -> usize {
    match tiles / WORTH_A_THREAD {
        0 | 1 => 1,
        most => most.min(MOST_THREADS).min(available_parallelism().map_or(1, usize::from)),
    }
}

pub fn share<T: Send>(threads: usize, parts: impl Iterator<Item = T> + Send, run: impl Fn(T) + Sync) {
    let parts = Mutex::new(parts);
    let work = || {
        while let Some(part) = parts.lock().ok().and_then(|mut parts| parts.next()) {
            run(part);
        }
    };
    std::thread::scope(|scope| {
        let _ = (1..threads).try_for_each(|_| start(scope, work).map(drop));
        work();
    });
}

pub fn both<First, Second: Send>(
    is_shared: bool,
    first: impl FnOnce() -> First,
    second: impl Fn() -> Second + Sync,
) -> (First, Second) {
    std::thread::scope(|scope| {
        let helper = if is_shared { start(scope, &second).ok() } else { None };
        (first(), helper.and_then(|helper| helper.join().ok()).unwrap_or_else(&second))
    })
}

fn start<'scope, T: Send + 'scope>(
    scope: &'scope Scope<'scope, '_>,
    work: impl FnOnce() -> T + Send + 'scope,
) -> std::io::Result<ScopedJoinHandle<'scope, T>> {
    #[cfg(test)]
    if !tests::granted() {
        return Err(std::io::ErrorKind::WouldBlock.into());
    }
    Builder::new().spawn_scoped(scope, work)
}

#[cfg(test)]
pub mod tests {
    use std::cell::Cell;

    thread_local! {
        static GRANTED: Cell<usize> = const { Cell::new(usize::MAX) };
    }

    pub fn granted() -> bool {
        GRANTED.with(|left| {
            let allowed = left.get() > 0;
            left.set(left.get().saturating_sub(1));
            allowed
        })
    }

    pub fn with_threads<T>(count: usize, run: impl FnOnce() -> T) -> T {
        GRANTED.with(|left| left.set(count));
        let result = run();
        GRANTED.with(|left| left.set(usize::MAX));
        result
    }
}
