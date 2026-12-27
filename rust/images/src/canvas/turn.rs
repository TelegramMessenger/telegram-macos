const BLOCK: usize = 16;

pub struct Turner {
    width: usize,
    height: usize,
    orientation: usize,
    output: Vec<u8>,
    held: Vec<u8>,
    first: usize,
}

impl Turner {
    pub fn new((width, height): (usize, usize), orientation: usize) -> Self {
        let output = vec![0; width * height * 4];
        Self { width, height, orientation, output, held: Vec::new(), first: 0 }
    }

    pub fn push(&mut self, line: &[u8]) {
        if self.orientation <= 1 {
            let at = self.first * self.width * 4;
            self.output[at..at + line.len()].copy_from_slice(line);
            self.first += 1;
            return;
        }
        self.held.extend_from_slice(line);
        if self.held.len() == BLOCK * self.width * 4 {
            self.place();
        }
    }

    fn place(&mut self) {
        let (width, height, orientation) = (self.width, self.height, self.orientation);
        let swaps = orientation > 4;
        let mirrors_x = matches!(orientation, 2 | 3 | 7 | 8);
        let mirrors_y = matches!(orientation, 3 | 4 | 6 | 7);
        let rows = self.held.len() / (width * 4);
        let held = self.held.as_chunks::<4>().0;
        let output = self.output.as_chunks_mut::<4>().0;
        for column in 0..width {
            let across = if mirrors_x { width - 1 - column } else { column };
            for row in 0..rows {
                let line = self.first + row;
                let down = if mirrors_y { height - 1 - line } else { line };
                let at = if swaps { across * height + down } else { down * width + across };
                output[at] = held[row * width + column];
            }
        }
        self.first += rows;
        self.held.clear();
    }

    pub fn finish(mut self) -> Vec<u8> {
        if !self.held.is_empty() {
            self.place();
        }
        self.output
    }
}
