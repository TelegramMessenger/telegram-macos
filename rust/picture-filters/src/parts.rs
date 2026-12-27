use std::sync::Mutex;
use std::thread::{Builder, Scope};

pub(crate) fn share<T: Send>(parts: impl ExactSizeIterator<Item = T> + Send, run: impl Fn(T) + Sync) {
    let helpers = parts.len().saturating_sub(1);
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
            let runs: Vec<AtomicUsize> = (0..8).map(|_| AtomicUsize::new(0)).collect();
            with_threads(given, || super::share(runs.iter(), |run| _ = run.fetch_add(1, Ordering::Relaxed)));
            assert!(runs.iter().all(|run| run.load(Ordering::Relaxed) == 1), "{given} threads");
        }
    }

    #[test]
    fn a_picture_is_the_same_without_any_thread() {
        let (width, height) = (640, 640);
        let picture: Vec<u8> =
            (0..width * height * 4).map(|at| if at % 4 == 3 { 255 } else { (at * 7 / 13) as u8 }).collect();
        let filtered = || {
            let mut pixels = picture.clone();
            let blur = crate::Gaussian::new(width, height, 9.0, 1, |_, _| true).expect("a blur");
            assert!(blur.blur_rgba(&mut pixels, width, height, width * 4));
            pixels
        };
        let expected = filtered();
        for given in [0, 1] {
            assert!(with_threads(given, filtered) == expected, "{given} threads");
        }
    }
}
