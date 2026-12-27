use std::sync::Mutex;
use std::thread::{Builder, Scope};

pub(super) fn share<T: Send>(parts: impl ExactSizeIterator<Item = T> + Send, run: impl Fn(T) + Sync) {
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
    use std::cell::Cell;
    use std::sync::atomic::{AtomicUsize, Ordering};

    use crate::canvas::{Area, Canvas, Grid, Layout, Planes, Space};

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

    fn with_threads<T>(count: usize, run: impl FnOnce() -> T) -> T {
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

    fn drawn(orientation: usize, target: (usize, usize), threads: usize) -> Vec<u8> {
        let (width, height) = (300, 200);
        let luma: Vec<u8> = (0..width * height).map(|at| (at * 7 / 13) as u8).collect();
        let blue: Vec<u8> = (0..width * height / 4).map(|at| at as u8).collect();
        let red: Vec<u8> = (0..width * height / 4).map(|at| (at / 3) as u8).collect();
        let tile = Planes {
            width,
            height,
            chroma_width: width / 2,
            chroma_height: height / 2,
            luma: &luma,
            blue: &blue,
            red: &red,
            matrix: 6,
            is_full_range: true,
        };
        let grid = Grid { cell_width: width, cell_height: height, columns: 2, matrix: None, is_full_range: None };
        let area = Area { x: 3, y: 5, width: 590, height: 390 };
        let layout = Layout { area, colour: grid, alpha: Some(grid), orientation };
        let mut canvas = Canvas::new(layout, target.0, target.1, true, Space::DisplayP3).expect("a canvas");
        canvas.limit_threads(threads);
        while canvas.next().is_some() {
            assert!(canvas.draw(&[tile, tile], &[tile, tile], &mut || false));
        }
        canvas.finish().expect("pixels")
    }

    #[test]
    fn a_picture_is_the_same_on_any_number_of_threads() {
        for orientation in 1..=8 {
            for target in [(590, 390), (197, 99)] {
                let expected = drawn(orientation, target, 1);
                for threads in [3, 8] {
                    assert!(drawn(orientation, target, threads) == expected, "{orientation} {target:?} {threads}");
                }
                assert!(
                    with_threads(0, || drawn(orientation, target, 8)) == expected,
                    "{orientation} {target:?} refused"
                );
            }
        }
    }
}
