#![forbid(unsafe_code)]

mod pixels;

const LUMA: [f64; 3] = [0.299, 0.587, 0.114];
const DIVISOR: f64 = 1024.0;
const JUST_BELOW_HALF: f64 = 0.499_999_999_999_999_94;
const PIXELS_PER_THREAD: usize = 1 << 16;
const MOST_THREADS: usize = 1 << 6;

#[derive(Clone, Copy, Debug)]
pub struct ContentFilter {
    matrix: [[f64; 3]; 3],
    is_identity: bool,
}

impl ContentFilter {
    pub fn new(saturation: f64, tint: Option<u32>) -> Self {
        let saturation = if saturation < 1.0 { saturation.max(0.0) } else { 1.0 };
        let mut matrix = [LUMA.map(|luma| (1.0 - saturation) * luma); 3];
        for (channel, row) in matrix.iter_mut().enumerate() {
            row[channel] += saturation;
            if let Some(tint) = tint {
                let scale = f64::from(tint >> (16 - 8 * channel) & 0xff) / 255.0;
                *row = row.map(|weight| weight * scale);
            }
        }
        Self { matrix, is_identity: saturation >= 1.0 && tint.is_none() }
    }

    #[inline]
    pub fn apply_rgb(&self, rgb: u32) -> u32 {
        if self.is_identity {
            return rgb;
        }
        let [red, green, blue] = [rgb >> 16, rgb >> 8, rgb].map(|level| f64::from(level & 0xff) / 255.0);
        let [red, green, blue] =
            self.matrix.map(|row| ((row[0] * red + row[1] * green + row[2] * blue) * 255.0 + JUST_BELOW_HALF) as u32);
        red << 16 | green << 8 | blue
    }

    pub fn apply_bgra(&self, pixels: &mut [u8], width: usize, height: usize, bytes_per_row: usize) {
        if self.is_identity || width == 0 || height == 0 || width > bytes_per_row / 4 {
            return;
        }
        let row_bytes = width * 4;
        let Some(end) = (height - 1).checked_mul(bytes_per_row).and_then(|start| start.checked_add(row_bytes)) else {
            return;
        };
        let Some(pixels) = pixels.get_mut(..end) else { return };
        let [red, green, blue] = self.matrix.map(|row| row.map(|weight| (weight * DIVISOR).round() as u16));
        let weights = [blue, green, red].map(|[red, green, blue]| [blue, green, red]);
        let filter = |rows: &mut [u8]| {
            let length = if row_bytes == bytes_per_row { rows.len() } else { row_bytes };
            pixels::filter(rows.chunks_mut(length.max(bytes_per_row)), length, &weights);
        };
        let threads = threads(width * height).min(height);
        if threads < 2 {
            return filter(pixels);
        }
        let chunks = std::sync::Mutex::new(pixels.chunks_mut(height.div_ceil(threads) * bytes_per_row));
        let work = || loop {
            let Some(rows) = chunks.lock().unwrap().next() else { break };
            filter(rows);
        };
        std::thread::scope(|scope| {
            for _ in 1..threads {
                if std::thread::Builder::new().spawn_scoped(scope, work).is_err() {
                    break;
                }
            }
            work();
        });
    }
}

fn threads(pixels: usize) -> usize {
    let most = (pixels / PIXELS_PER_THREAD).min(MOST_THREADS);
    if most < 2 { most } else { most.min(std::thread::available_parallelism().map_or(1, usize::from)) }
}
