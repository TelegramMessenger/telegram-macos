use super::{Result, check};

pub(super) struct Coder<'a>(telegram_jpeg_2000::Coder<'a>);

impl<'a> Coder<'a> {
    pub(super) fn new(bytes: &'a [u8]) -> Self {
        Self(telegram_jpeg_2000::Coder::new(bytes))
    }

    #[inline(always)]
    pub(super) fn bit(&mut self, states: &mut [u8], index: usize) -> usize {
        self.0.bit(&mut states[index])
    }

    pub(super) fn number(&mut self, states: &mut [u8]) -> Result<Option<i64>> {
        let mut path = 1;
        let mut next = || {
            let bit = self.bit(states, path);
            path = if path < 256 { path << 1 | bit } else { (path << 1 | bit) & 511 | 256 };
            bit as i64
        };
        let negative = next() != 0;
        let (size, base) =
            [(2, 0), (4, 4), (6, 20), (8, 84), (12, 340)].into_iter().find(|_| next() == 0).unwrap_or((32, 4436));
        let value = (0..size).fold(0, |v, _| (v << 1) | next()) + base;
        check(value < 1 << 31)?;
        Ok(if negative { (value != 0).then_some(-value) } else { Some(value) })
    }

    pub(super) fn symbol(&mut self, states: &mut [u8], size: usize) -> usize {
        let mut path = 1;
        for _ in 0..size {
            path = (path << 1) | self.bit(states, path);
        }
        path - (1 << size)
    }
}
