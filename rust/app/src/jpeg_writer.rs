use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::Mutex;
use telegram_jpeg_writer::{
    encode as encode_baseline,
    photo::{Encoder, Layout, fits},
};

const BASELINE_HEADER: usize = 32;

pub fn encode(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() < BASELINE_HEADER {
            return None;
        }
        let width = i64::from_le_bytes(input[0..8].try_into().ok()?);
        let height = i64::from_le_bytes(input[8..16].try_into().ok()?);
        let quality = f64::from_le_bytes(input[16..24].try_into().ok()?);
        let profile_len = usize::try_from(u64::from_le_bytes(input[24..32].try_into().ok()?)).ok()?;
        let rest = &input[BASELINE_HEADER..];
        let (profile_bytes, rgba) = rest.split_at_checked(profile_len)?;
        let profile = if profile_bytes.is_empty() { None } else { Some(profile_bytes) };
        encode_baseline(width, height, rgba, quality, profile)
    })
}

pub fn photo_fits(_id: u64, input: &[u8], _output: &mut [u8]) -> bool {
    if input.len() != 16 {
        return false;
    }
    let Ok(w) = input[0..8].try_into() else { return false };
    let Ok(h) = input[8..16].try_into() else { return false };
    fits(i64::from_le_bytes(w), i64::from_le_bytes(h))
}

pub fn photo_start(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if input.len() != 24 {
                return None;
            }
            let width = i64::from_le_bytes(input[0..8].try_into().ok()?);
            let height = i64::from_le_bytes(input[8..16].try_into().ok()?);
            let quality = f32::from_le_bytes(input[16..20].try_into().ok()?);
            let layout = match u32::from_le_bytes(input[20..24].try_into().ok()?) {
                0 => Layout::Bgrx,
                1 => Layout::PremultipliedRgba,
                _ => return None,
            };
            let encoder = Encoder::new(width, height, quality, layout)?;
            Some(Mutex::new(Some(encoder)))
        },
    )
}

pub fn photo_add(id: u64, input: &[u8], _output: &mut [u8]) -> bool {
    let Some(kept) = find::<Mutex<Option<Encoder>>>(id) else {
        return false;
    };
    let Ok(mut slot) = kept.lock() else {
        return false;
    };
    let ok = slot.as_mut().is_some_and(|encoder| encoder.add_strip(input));
    if !ok {
        *slot = None;
    }
    ok
}

pub fn photo_finish(id: u64, _input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let kept = find::<Mutex<Option<Encoder>>>(id)?;
        let mut slot = kept.lock().ok()?;
        let encoder = slot.take()?;
        encoder.finish()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        answer.state == 0
    }

    #[test]
    fn encodes_baseline_and_checks_photo_bounds() {
        let mut base = Vec::with_capacity(32 + 64);
        base.extend_from_slice(&4i64.to_le_bytes());
        base.extend_from_slice(&4i64.to_le_bytes());
        base.extend_from_slice(&0.85f64.to_le_bytes());
        base.extend_from_slice(&0u64.to_le_bytes());
        base.extend_from_slice(&[200u8; 64]);
        assert!(is_done(encode(0, &base)));
        assert!(!is_done(encode(0, &[0u8; 8])));

        let mut dims = [0u8; 16];
        dims[0..8].copy_from_slice(&65500i64.to_le_bytes());
        dims[8..16].copy_from_slice(&8196i64.to_le_bytes());
        assert!(photo_fits(0, &dims, &mut []));
        dims[8..16].copy_from_slice(&8197i64.to_le_bytes());
        assert!(!photo_fits(0, &dims, &mut []));
    }
}
