use std::sync::Mutex;
use std::thread::{Builder, Scope};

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
    use crate::photo::{Layout, encode_rows_on};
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
    fn a_photo_is_the_same_when_the_system_refuses_threads() {
        let pixels: Vec<u8> = (0..519 * 263 * 4).map(|at| (at * 7 / 13) as u8).collect();
        let write = |threads| {
            encode_rows_on(519, 263, 0.9, Layout::Bgrx, threads, |rows| pixels.get(rows.start * 2076..rows.end * 2076))
        };
        let expected = write(1);
        assert!(expected.is_some());
        for given in [0, 1, 3, usize::MAX] {
            GRANTED.with(|left| left.set(given));
            assert!(write(8) == expected, "{given} threads");
        }
    }
}
