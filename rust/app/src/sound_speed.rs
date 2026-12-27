use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_sound_speed::{SoundSpeed, apply_gain};

type Kept = Mutex<(SoundSpeed, f64, f32)>;

fn open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if id != 0 {
                return None;
            }
            let Ok(bytes) = <&[u8; 16]>::try_from(input) else {
                return None;
            };
            let rate = usize::try_from(u64::from_le_bytes(bytes[0..8].try_into().unwrap())).ok()?;
            let channels =
                usize::try_from(u64::from_le_bytes(bytes[8..16].try_into().unwrap())).ok()?;
            Some(Mutex::new((
                SoundSpeed::new(rate, channels)?,
                1.0_f64,
                1.0_f32,
            )))
        },
    )
}

fn reset(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() || !output.is_empty() {
        return false;
    }
    let Some(kept) = find::<Kept>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    state.0.reset();
    true
}

fn input_len(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(params) = <&[u8; 24]>::try_from(input) else {
        return false;
    };
    let Ok(place) = <&mut [u8; 8]>::try_from(output) else {
        return false;
    };
    let Some(output_len) =
        usize::try_from(u64::from_le_bytes(params[0..8].try_into().unwrap())).ok()
    else {
        return false;
    };
    let speed = f64::from_le_bytes(params[8..16].try_into().unwrap());
    let gain = f32::from_le_bytes(params[16..20].try_into().unwrap());
    let Some(kept) = find::<Kept>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    state.1 = speed;
    state.2 = gain;
    *place = (state.0.input_len(output_len, speed) as u64).to_le_bytes();
    true
}

fn render(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<Kept>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let (speed, gain) = (state.1, state.2);
    state.0.render(input, output, speed, gain);
    true
}

fn gain(bits: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(bits) = u32::try_from(bits) else {
        return false;
    };
    if input.len() != output.len() {
        return false;
    }
    output.copy_from_slice(input);
    apply_gain(output, f32::from_bits(bits));
    true
}

loom_bridge::border! {
    answer telegram_sound_speed_open = open;
}

loom_bridge::border! {
    fill telegram_sound_speed_reset = reset;
    fill telegram_sound_speed_input_len = input_len;
    fill telegram_sound_speed_render = render;
    fill telegram_sound_speed_apply_gain = gain;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    #[test]
    fn sound_speed_checks_inputs_and_renders() {
        let format = |rate: u64, ch: u64| [rate.to_le_bytes(), ch.to_le_bytes()].concat();
        assert!(id(open(0, &format(0, 2))).is_none());
        assert!(id(open(0, &format(48_000, 3))).is_none());
        assert!(id(open(1, &format(48_000, 2))).is_none());
        assert!(id(open(0, &[0; 15])).is_none());
        let proc = id(open(0, &format(48_000, 2))).unwrap();
        let mut params = [0u8; 24];
        params[0..8].copy_from_slice(&3840u64.to_le_bytes());
        params[8..16].copy_from_slice(&1.5f64.to_le_bytes());
        params[16..20].copy_from_slice(&0.5f32.to_le_bytes());
        let mut needed = [0u8; 8];
        assert!(!input_len(proc, &params[..23], &mut needed));
        assert!(!input_len(proc, &params, &mut [0; 7]));
        assert!(input_len(proc, &params, &mut needed));
        let count = u64::from_le_bytes(needed) as usize;
        assert!(count > 3840);
        let input = vec![0u8; count];
        let mut output = vec![1u8; 3840];
        assert!(render(proc, &input, &mut output));
        assert!(output.iter().all(|&b| b == 0));
        assert!(!reset(proc, &[1], &mut []));
        assert!(reset(proc, &[], &mut []));
        let sample = 1000i16.to_le_bytes();
        let mut scaled = [0u8; 2];
        assert!(!gain(u64::from(u32::MAX) + 1, &sample, &mut scaled));
        assert!(!gain(u64::from(0.5f32.to_bits()), &sample, &mut [0; 1]));
        assert!(gain(u64::from(0.5f32.to_bits()), &sample, &mut scaled));
        assert_eq!(i16::from_le_bytes(scaled), 500);
    }
}
