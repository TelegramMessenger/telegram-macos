#![forbid(unsafe_code)]

mod band;
mod number;

const LARGEST_SHORT_COLUMN: usize = 257;
const LARGEST_SINGLE_MEAN: usize = 103;
const LARGEST_DOUBLE_MEAN: usize = 2895;
const PIXELS_PER_THREAD: usize = 1 << 18;
const MOST_THREADS: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Plan {
    box_size: usize,
    iterations: usize,
}

impl Plan {
    pub fn new(radius: f64, iterations: i64) -> Option<Self> {
        let size = radius.max(0.0).trunc();
        if !radius.is_finite() || size > f64::from(u32::MAX) {
            return None;
        }
        Some(Self { box_size: size as usize | 1, iterations: usize::try_from(iterations).ok()? })
    }

    pub fn box_size(&self) -> usize {
        self.box_size
    }

    pub fn iterations(&self) -> usize {
        self.iterations
    }

    pub fn is_identity(&self) -> bool {
        self.box_size == 1 || self.iterations == 0
    }

    pub fn apply(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if width == 0 || height == 0 || width > row_bytes / 4 || height > pixels.len() / row_bytes {
            return false;
        }
        if self.is_identity() {
            return true;
        }
        if self.box_size as u64 > u64::MAX / 256 / self.box_size as u64 {
            return false;
        }
        let picture = band::Picture { width, height, row_bytes, half: self.box_size / 2 };
        let rows = &mut pixels[..height * row_bytes];
        for _ in 0..self.iterations {
            blur(rows, &picture, self.box_size);
        }
        true
    }
}

fn blur(rows: &mut [u8], picture: &band::Picture, box_size: usize) {
    let area = box_size as u64 * box_size as u64;
    if box_size <= LARGEST_SINGLE_MEAN {
        picture.blur::<u16, u32>(rows, number::single_mean(area));
    } else if box_size <= LARGEST_SHORT_COLUMN {
        picture.blur::<u16, u32>(rows, number::double_mean(area));
    } else if box_size <= LARGEST_DOUBLE_MEAN {
        picture.blur::<u32, u32>(rows, number::double_mean(area));
    } else {
        picture.blur::<u64, u64>(rows, number::whole_mean(area));
    }
}

fn threads(picture: &band::Picture) -> usize {
    let most = (picture.width * picture.height / PIXELS_PER_THREAD).min(picture.height / (picture.half + 1));
    if most < 2 {
        return 1;
    }
    most.min(MOST_THREADS).min(std::thread::available_parallelism().map_or(1, usize::from))
}
