use super::parts;

const BLOCK: usize = 16;
const TILE: usize = 32;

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
        let held = std::mem::take(&mut self.held);
        self.place_lines(&held, 1);
        self.held = held;
        self.held.clear();
    }

    pub fn place_lines(&mut self, lines: &[u8], threads: usize) {
        let (width, height, orientation) = (self.width, self.height, self.orientation);
        let swaps = orientation > 4;
        let mirrors_x = matches!(orientation, 2 | 3 | 7 | 8);
        let mirrors_y = matches!(orientation, 3 | 4 | 6 | 7);
        let rows = lines.len() / (width * 4);
        let held = lines.as_chunks::<4>().0;
        let first = self.first;
        self.first += rows;
        if rows == 0 {
            return;
        }
        if swaps {
            let each = width.div_ceil(threads).max(1);
            let targets = self.output.chunks_mut(each * height * 4).enumerate();
            parts::share(targets, |(part, output)| {
                let output = output.as_chunks_mut::<4>().0;
                for (tile, outputs) in output.chunks_mut(TILE * height).enumerate() {
                    let start = part * each + tile * TILE;
                    for block in (0..rows).step_by(BLOCK) {
                        let count = BLOCK.min(rows - block);
                        let lines: [&[[u8; 4]]; BLOCK] = std::array::from_fn(|at| {
                            let at = at.min(count - 1);
                            let row = block + if mirrors_y { count - 1 - at } else { at };
                            &held[row * width..][..width]
                        });
                        let low = first + block;
                        let low = if mirrors_y { height - low - count } else { low };
                        for (place, out) in outputs.chunks_exact_mut(height).enumerate() {
                            let across = start + place;
                            let column = if mirrors_x { width - 1 - across } else { across };
                            let out = &mut out[low..low + count];
                            if let Ok(out) = <&mut [[u8; 4]; BLOCK]>::try_from(&mut *out) {
                                *out = std::array::from_fn(|row| lines[row][column]);
                            } else {
                                for (out, line) in out.iter_mut().zip(&lines) {
                                    *out = line[column];
                                }
                            }
                        }
                    }
                }
            });
            return;
        }
        let low = if mirrors_y { height - first - rows } else { first };
        let target = &mut self.output[low * width * 4..(low + rows) * width * 4];
        let each = rows.div_ceil(threads).max(1);
        parts::share(target.chunks_mut(each * width * 4).enumerate(), |(part, output)| {
            for (place, out) in output.as_chunks_mut::<4>().0.chunks_exact_mut(width).enumerate() {
                let down = part * each + place;
                let row = if mirrors_y { rows - 1 - down } else { down };
                let source = &held[row * width..][..width];
                if mirrors_x {
                    for (out, pixel) in out.iter_mut().zip(source.iter().rev()) {
                        *out = *pixel;
                    }
                } else {
                    out.copy_from_slice(source);
                }
            }
        });
    }

    pub fn finish(mut self) -> Vec<u8> {
        if !self.held.is_empty() {
            self.place();
        }
        self.output
    }
}
