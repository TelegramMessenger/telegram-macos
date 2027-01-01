use std::thread::{Builder, Scope};

pub(crate) fn start<'scope>(scope: &'scope Scope<'scope, '_>, work: impl FnOnce() + Send + 'scope) -> std::io::Result<()> {
    #[cfg(test)]
    if !tests::granted() {
        return Err(std::io::ErrorKind::WouldBlock.into());
    }
    Builder::new().spawn_scoped(scope, work).map(drop)
}

#[cfg(test)]
pub(crate) mod tests {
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

    pub(crate) fn with_threads<T>(count: usize, run: impl FnOnce() -> T) -> T {
        GRANTED.with(|left| left.set(count));
        let result = run();
        GRANTED.with(|left| left.set(usize::MAX));
        result
    }
}

#[cfg(test)]
mod pictures {
    use super::tests::with_threads;
    use crate::{ChatNeuralFrame, NeuralRaster, Size};

    const SIZE: Size = Size::new(1200.0, 900.0);
    const WHITE: [f32; 4] = [1.0; 4];

    #[test]
    fn frames_are_the_same_whenever_the_system_refuses_a_thread() {
        let mut frame = ChatNeuralFrame::new();
        frame.core = [600.0, 450.0, 300.0, 0.8];
        frame.disk = [600.0, 450.0, 400.0, 0.7];
        let raster = || NeuralRaster::new().render(&frame, WHITE, WHITE, SIZE, 1.0).pixels.map(|p| p.bytes);
        let expected = raster();
        assert!(expected.is_some());
        for given in [0, 1] {
            assert!(with_threads(given, raster) == expected, "{given} threads");
        }
    }
}
