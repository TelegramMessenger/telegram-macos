pub const UNIT: f32 = 1.0 / 65_536.0;

const LOUDEST: f32 = 4.0;
const WHOLE: f32 = 12_582_912.0;

pub fn apply_gain(sound: &mut [u8], gain: f32) {
    let gain = if gain.is_finite() && gain > 0.0 { gain.min(LOUDEST) } else { 0.0 };
    let samples = sound.as_chunks_mut().0;
    if gain == 0.0 {
        samples.fill([0; 2]);
    } else if gain != 1.0 {
        for bytes in samples {
            *bytes = narrow(widen(i16::from_le_bytes(*bytes)) * (gain * UNIT)).to_le_bytes();
        }
    }
}

pub fn widen(sample: i16) -> f32 {
    (i32::from(sample) << 16) as f32
}

pub fn narrow(value: f32) -> i16 {
    let whole = f32::from_bits(value.to_bits() | 1) + WHOLE;
    (whole.to_bits() as i32 - WHOLE.to_bits() as i32).clamp(i16::MIN.into(), i16::MAX.into()) as i16
}
