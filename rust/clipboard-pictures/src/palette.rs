pub(crate) struct Palette<'a> {
    bits: usize,
    entries: &'a [[u8; 4]],
}

impl<'a> Palette<'a> {
    pub(crate) fn new(bits: usize, entries: &'a [[u8; 4]], pixels: &[u8], stride: usize, width: usize) -> Option<Self> {
        let palette = Self { bits, entries };
        if entries.len() != 1 << bits
            && pixels.chunks_exact(stride).any(|row| (0..width).any(|x| palette.index(row, x) >= entries.len()))
        {
            return None;
        }
        Some(palette)
    }

    fn index(&self, row: &[u8], x: usize) -> usize {
        match self.bits {
            1 => (row[x / 8] >> (7 - x % 8) & 1) as usize,
            4 => (row[x / 2] >> (4 * (1 - x % 2)) & 15) as usize,
            _ => row[x] as usize,
        }
    }

    pub(crate) fn paint(&self, row: &[u8], output: &mut [u8]) {
        for (x, pixel) in output.as_chunks_mut::<4>().0.iter_mut().enumerate() {
            let [blue, green, red, _reserved] = self.entries[self.index(row, x)];
            *pixel = [red, green, blue, 255];
        }
    }
}
