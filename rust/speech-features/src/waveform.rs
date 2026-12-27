pub const MAX_BITSTREAM_BYTES: usize = 1024 * 1024;
pub const MAX_WAVEFORM_SAMPLES: usize = MAX_BITSTREAM_BYTES * 8 / 5;
pub const MAX_PEAKS_COUNT: usize = 65536;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AudioWaveform {
    pub samples: Vec<u8>,
    pub peak: i32,
}

impl AudioWaveform {
    pub fn new(samples: Vec<u8>, peak: i32) -> Self {
        Self { samples, peak }
    }

    pub fn from_bitstream(bitstream: &[u8], bits_per_sample: usize) -> Self {
        if bits_per_sample != 5 || bitstream.len() > MAX_BITSTREAM_BYTES {
            return Self { samples: Vec::new(), peak: 31 };
        }
        let num_samples = bitstream.len() * 8 / 5;
        let mut result = vec![0_u8; num_samples * 2];
        let full_blocks = bitstream.len() / 5;
        let in_chunks = bitstream[..full_blocks * 5].chunks_exact(5);
        let out_chunks = result[..full_blocks * 16].chunks_exact_mut(16);
        for (src, dst) in in_chunks.zip(out_chunks) {
            let bits = u64::from(src[0])
                | (u64::from(src[1]) << 8)
                | (u64::from(src[2]) << 16)
                | (u64::from(src[3]) << 24)
                | (u64::from(src[4]) << 32);
            dst[0] = (bits & 31) as u8;
            dst[2] = ((bits >> 5) & 31) as u8;
            dst[4] = ((bits >> 10) & 31) as u8;
            dst[6] = ((bits >> 15) & 31) as u8;
            dst[8] = ((bits >> 20) & 31) as u8;
            dst[10] = ((bits >> 25) & 31) as u8;
            dst[12] = ((bits >> 30) & 31) as u8;
            dst[14] = ((bits >> 35) & 31) as u8;
        }
        for index in full_blocks * 8..num_samples {
            let bit_offset = index * 5;
            let byte_offset = bit_offset / 8;
            let shift = bit_offset % 8;
            let mut value = u16::from(bitstream[byte_offset]) >> shift;
            if shift > 3 {
                value |= u16::from(bitstream[byte_offset + 1]) << (8 - shift);
            }
            result[index * 2] = (value & 31) as u8;
        }
        Self { samples: result, peak: 31 }
    }

    pub fn make_bitstream(&self) -> Vec<u8> {
        make_bitstream(&self.samples, self.peak)
    }

    pub fn peaks(&self, count: usize) -> Vec<f64> {
        peaks_from_samples(&self.samples, count)
    }

    pub fn peaks_raw(&self, count: usize) -> (Vec<u16>, f64) {
        peaks_raw_from_samples(&self.samples, count)
    }
}

#[inline(always)]
fn sample_to_5bit(lo: u8, hi: u8, peak: i32) -> u64 {
    let raw = i16::from_le_bytes([lo, hi]);
    let amplitude = i32::from(raw).abs();
    ((amplitude * 31) / peak).min(31) as u64
}

pub fn make_bitstream(samples: &[u8], peak: i32) -> Vec<u8> {
    let num_samples = samples.len() / 2;
    if num_samples > MAX_WAVEFORM_SAMPLES {
        return Vec::new();
    }
    let bitstream_length = (num_samples * 5 + 7) / 8;
    let mut result = vec![0_u8; bitstream_length];
    if peak <= 0 {
        return result;
    }
    let full_blocks = num_samples / 8;
    let in_chunks = samples[..full_blocks * 16].chunks_exact(16);
    let out_chunks = result[..full_blocks * 5].chunks_exact_mut(5);
    for (src, dst) in in_chunks.zip(out_chunks) {
        let bits = sample_to_5bit(src[0], src[1], peak)
            | (sample_to_5bit(src[2], src[3], peak) << 5)
            | (sample_to_5bit(src[4], src[5], peak) << 10)
            | (sample_to_5bit(src[6], src[7], peak) << 15)
            | (sample_to_5bit(src[8], src[9], peak) << 20)
            | (sample_to_5bit(src[10], src[11], peak) << 25)
            | (sample_to_5bit(src[12], src[13], peak) << 30)
            | (sample_to_5bit(src[14], src[15], peak) << 35);
        let bytes = bits.to_le_bytes();
        dst[0] = bytes[0];
        dst[1] = bytes[1];
        dst[2] = bytes[2];
        dst[3] = bytes[3];
        dst[4] = bytes[4];
    }
    for index in full_blocks * 8..num_samples {
        let value = sample_to_5bit(samples[index * 2], samples[index * 2 + 1], peak) as u16;
        let bit_offset = index * 5;
        let byte_offset = bit_offset / 8;
        let shift = bit_offset % 8;
        result[byte_offset] |= (value << shift) as u8;
        if shift > 3 {
            result[byte_offset + 1] |= (value >> (8 - shift)) as u8;
        }
    }
    result
}

pub fn peaks_raw_from_samples(samples: &[u8], count: usize) -> (Vec<u16>, f64) {
    let source_count = samples.len() / 2;
    if count == 0 || count > MAX_PEAKS_COUNT || source_count == 0 {
        return (Vec::new(), 1.0);
    }
    let aligned = &samples[..source_count * 2];
    let mut max_sample: u16 = 0;
    for pair in aligned.chunks_exact(2) {
        let sample = u16::from_le_bytes([pair[0], pair[1]]);
        if sample > max_sample {
            max_sample = sample;
        }
    }
    let inv_scale = 1.0_f64 / 1.0_f64.max(f64::from(max_sample));
    let quotient = source_count / count;
    let remainder = source_count % count;
    let mut peaks = vec![0_u16; count];
    for (index, slot) in peaks.iter_mut().enumerate() {
        let idx = index as u128;
        let q = quotient as u128;
        let r = remainder as u128;
        let c = count as u128;
        let start = (idx * q + idx * r / c) as usize;
        let next = ((idx + 1) * q + (idx + 1) * r / c) as usize;
        let end = source_count.min((start + 1).max(next));
        let mut peak: u16 = 0;
        for pair in aligned[start * 2..end * 2].chunks_exact(2) {
            let sample = u16::from_le_bytes([pair[0], pair[1]]);
            if sample > peak {
                peak = sample;
            }
        }
        *slot = peak;
    }
    (peaks, inv_scale)
}

pub fn peaks_from_samples(samples: &[u8], count: usize) -> Vec<f64> {
    let (peaks, inv_scale) = peaks_raw_from_samples(samples, count);
    peaks.into_iter().map(|peak| f64::from(peak) * inv_scale).collect()
}
