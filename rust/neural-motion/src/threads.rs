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
    use crate::{ChatNeuralFrame, NeuralMosaic, NeuralPixels, NeuralRaster, Size};

    const SIZE: Size = Size::new(1200.0, 900.0);
    const WHITE: [f32; 4] = [1.0; 4];

    #[test]
    fn frames_are_the_same_whenever_the_system_refuses_a_thread() {
        let mut frame = ChatNeuralFrame::new();
        frame.core = [600.0, 450.0, 300.0, 0.8];
        frame.disk = [600.0, 450.0, 400.0, 0.7];
        let raster = || NeuralRaster::new().render(&frame, WHITE, WHITE, SIZE, 1.0, None).pixels.map(|p| p.bytes);
        let homes = NeuralMosaic::homes(SIZE, 300.0, 8.0);
        let mosaic = || {
            let mut mosaic = NeuralMosaic::new();
            mosaic.set_source(NeuralPixels::new(vec![200; 64 * 64 * 4], 64, 64));
            let center = [600.0, 450.0];
            mosaic.render(&frame, &homes, 2.0, 0.5, center, 300.0, 8.0, SIZE, 1.0).map(|p| p.bytes)
        };
        let (expected_raster, expected_mosaic) = (raster(), mosaic());
        assert!(expected_raster.is_some() && expected_mosaic.is_some());
        for given in [0, 1] {
            assert!(with_threads(given, raster) == expected_raster, "raster, {given} threads");
            assert!(with_threads(given, mosaic) == expected_mosaic, "mosaic, {given} threads");
        }
    }
}
