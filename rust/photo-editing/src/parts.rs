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
mod tests {
    use crate::{PhotoCut, Turn};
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
    fn a_cut_is_the_same_when_the_system_refuses_threads() {
        let (width, height) = (519usize, 263usize);
        let source: Vec<u8> = (0..width * height * 4).map(|at| (at * 7 / 13) as u8).collect();
        let cut = PhotoCut::new(width as i64, height as i64, Some(Turn::Right), true, None).unwrap();
        let expected = cut.pixels_on(&source, 1).unwrap();
        for given in [0, 1, 3, usize::MAX] {
            GRANTED.with(|left| left.set(given));
            assert!(cut.pixels_on(&source, 8).unwrap() == expected, "{given} threads");
        }
    }
}
