#![forbid(unsafe_code)]

pub const WIDE_COUNT: usize = 1 << 16;
pub const BYTE_COUNT: usize = 1 << 8;

fn wide_spans(saturation: f64, mut fill: impl FnMut(usize, usize, u16)) {
    let scale = 0.0_f64.max(saturation);
    if scale == 0.0 {
        fill(0, WIDE_COUNT, 32768);
        return;
    }
    if scale.is_infinite() {
        fill(0, 32768, 0);
        fill(32768, WIDE_COUNT, 65472);
        return;
    }
    let mut first = 0usize;
    for bucket in 1..1024 {
        let threshold = f64::from(bucket * 64) - 0.5;
        let matches = |sample: usize| {
            32768.0 + (sample as f64 - 32768.0) * scale >= threshold
        };
        let guess = (((threshold - 32768.0) / scale) + 32768.0).ceil() as usize;
        let mut edge = guess.clamp(first, WIDE_COUNT);
        if (edge < WIDE_COUNT && !matches(edge)) || (edge > first && matches(edge - 1)) {
            let mut lo = first;
            let mut hi = WIDE_COUNT;
            while lo < hi {
                let mid = lo + (hi - lo) / 2;
                if matches(mid) { hi = mid; } else { lo = mid + 1; }
            }
            edge = lo;
        }
        fill(first, edge, ((bucket - 1) * 64) as u16);
        first = edge;
        if first == WIDE_COUNT { return; }
    }
    fill(first, WIDE_COUNT, 65472);
}

pub fn wide_table(saturation: f64) -> Vec<u16> {
    let mut result = vec![0u16; WIDE_COUNT];
    wide_spans(saturation, |first, edge, value| result[first..edge].fill(value));
    result
}

pub fn wide_runs(saturation: f64) -> [u32; 1024] {
    let mut counts = [0; 1024];
    wide_spans(saturation, |first, edge, value| counts[usize::from(value >> 6)] = (edge-first) as u32);
    counts
}

pub fn byte_table(saturation: f64) -> Vec<u8> {
    (0..=u8::MAX)
        .map(|sample| {
            (128.0 + (f64::from(sample) - 128.0) * saturation)
                .round()
                .min(255.0)
                .max(0.0) as u8
        })
        .collect()
}
