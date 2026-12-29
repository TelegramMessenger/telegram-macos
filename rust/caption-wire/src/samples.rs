use crate::MAXIMUM_APPEND_SAMPLES;

fn clamp_sample(bytes: [u8; 4]) -> f32 {
    let sample = f32::from_le_bytes(bytes);
    let raised = if sample >= -1.0 { sample } else { -1.0 };
    let limited = if raised < 1.0 { raised } else { 1.0 };
    if sample.is_finite() { limited } else { 0.0 }
}

pub fn encode_samples(samples: &[f32]) -> Vec<u8> {
    samples.iter().map(|sample| sample.to_le_bytes()).collect::<Vec<_>>().into_flattened()
}

pub fn encode_ne_samples_into(input: &[u8], output: &mut [u8]) -> bool {
    let (src, src_rest) = input.as_chunks::<4>();
    let (dst, dst_rest) = output.as_chunks_mut::<4>();
    if !src_rest.is_empty() || !dst_rest.is_empty() || src.len() != dst.len() {
        return false;
    }
    for (source, target) in src.iter().zip(dst.iter_mut()) {
        *target = f32::from_ne_bytes(*source).to_le_bytes();
    }
    true
}

pub fn decode_samples(data: &[u8]) -> Option<Vec<f32>> {
    let (samples, rest) = data.as_chunks::<4>();
    if !rest.is_empty() || samples.len() > MAXIMUM_APPEND_SAMPLES {
        return None;
    }
    Some(samples.iter().map(|bytes| clamp_sample(*bytes)).collect())
}

pub fn decode_samples_into_ne(data: &[u8], output: &mut [u8]) -> bool {
    let (samples, rest) = data.as_chunks::<4>();
    let (dst, dst_rest) = output.as_chunks_mut::<4>();
    if !rest.is_empty() || !dst_rest.is_empty() || samples.len() != dst.len() || samples.len() > MAXIMUM_APPEND_SAMPLES {
        return false;
    }
    for (bytes, target) in samples.iter().zip(dst.iter_mut()) {
        *target = clamp_sample(*bytes).to_ne_bytes();
    }
    true
}
