pub struct Scaler {
    source: (usize, usize),
    target: (usize, usize),
    widths: Vec<usize>,
    sums: Vec<[u64; 4]>,
    output: Vec<u8>,
    row: usize,
    count: usize,
    left: usize,
}

impl Scaler {
    pub fn new(source: (usize, usize), target: (usize, usize)) -> Self {
        let edge = |column: usize| column * source.0 / target.0;
        let kept = if source == target { 0 } else { target.0 };
        let mut scaler = Self {
            source,
            target,
            widths: (0..kept).map(|column| edge(column + 1) - edge(column)).collect(),
            sums: vec![[0; 4]; kept],
            output: vec![0; kept * 4],
            row: 0,
            count: 0,
            left: 0,
        };
        scaler.start();
        scaler
    }

    fn start(&mut self) {
        self.count = (self.row + 1) * self.source.1 / self.target.1 - self.row * self.source.1 / self.target.1;
        self.left = self.count;
    }

    pub fn is_whole(&self) -> bool {
        self.source == self.target
    }

    pub fn append(&mut self, line: &[u8], mut emit: impl FnMut(&[u8])) {
        if self.is_whole() {
            return emit(line);
        }
        let mut rest = line.as_chunks::<4>().0;
        for (sum, &width) in self.sums.iter_mut().zip(&self.widths) {
            let (pixels, tail) = rest.split_at(width);
            rest = tail;
            let mut row = [0_u32; 4];
            for pixel in pixels {
                for (row, &value) in row.iter_mut().zip(pixel) {
                    *row += u32::from(value);
                }
            }
            for (sum, row) in sum.iter_mut().zip(row) {
                *sum += u64::from(row);
            }
        }
        self.left -= 1;
        if self.left != 0 {
            return;
        }
        let pixels = self.output.as_chunks_mut::<4>().0;
        for ((pixel, sum), &width) in pixels.iter_mut().zip(&mut self.sums).zip(&self.widths) {
            let count = (width * self.count) as u64;
            *pixel = sum.map(|sum| (sum / count) as u8);
            *sum = [0; 4];
        }
        emit(&self.output);
        self.row += 1;
        if self.row < self.target.1 {
            self.start();
        }
    }
}
