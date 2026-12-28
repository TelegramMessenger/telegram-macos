use crate::MAXIMUM_APPEND_SAMPLES;

pub fn encode_samples(samples: &[f32]) -> Vec<u8> {
    samples.iter().map(|sample| sample.to_le_bytes()).collect::<Vec<_>>().into_flattened()
}

pub fn decode_samples(data: &[u8]) -> Option<Vec<f32>> {
    let (samples, rest) = data.as_chunks::<4>();
    if !rest.is_empty() || samples.len() > MAXIMUM_APPEND_SAMPLES {
        return None;
    }
    let decoded = samples.iter().map(|bytes| {
        let sample = f32::from_le_bytes(*bytes);
        let raised = if sample >= -1.0 { sample } else { -1.0 };
        let limited = if raised < 1.0 { raised } else { 1.0 };
        if sample.is_finite() { limited } else { 0.0 }
    });
    Some(decoded.collect())
}
