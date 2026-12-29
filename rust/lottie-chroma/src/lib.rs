#![forbid(unsafe_code)]

pub const WIDE_COUNT: usize = 1 << 16;
pub const BYTE_COUNT: usize = 1 << 8;

pub fn wide_table(saturation: f64) -> Vec<u16> {
    let scale = 0.0_f64.max(saturation);
    let mut result = vec![0u16; WIDE_COUNT];
    if scale == 0.0 {
        result.fill(32768);
        return result;
    }
    if scale.is_infinite() {
        result[32768..].fill(65472);
        return result;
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
                if matches(mid) {
                    hi = mid;
                } else {
                    lo = mid + 1;
                }
            }
            edge = lo;
        }
        result[first..edge].fill(((bucket - 1) * 64) as u16);
        first = edge;
        if first == WIDE_COUNT {
            return result;
        }
    }
    result[first..].fill(65472);
    result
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
