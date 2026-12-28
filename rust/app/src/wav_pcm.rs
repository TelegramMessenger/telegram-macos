use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_wav_pcm::{Failure, Limits, decode_wav};

fn number(input: &mut &[u8]) -> Option<i64> {
    let (word, rest) = input.split_first_chunk::<8>()?;
    *input = rest;
    Some(i64::from_le_bytes(*word))
}

pub fn decode(mode: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    keep(|value: &WavBytes| value.0.len(), || {
        let limits = match mode {
            0 => Limits::PLUGIN,
            1 => Limits {
                max_file_bytes: number(&mut input)?,
                max_seconds: f64::from_bits(number(&mut input)? as u64),
                max_payload_bytes: number(&mut input)?,
                min_sample_rate: number(&mut input)?,
                max_sample_rate: number(&mut input)?,
                max_channels: number(&mut input)?,
            },
            _ => return None,
        };
        Some(WavBytes(match decode_wav(input, "wav", limits) {
            Ok(data) => data,
            Err(Failure::Unsupported) => vec![1],
            Err(Failure::Malformed) => vec![2],
            Err(Failure::TooLarge) => vec![3],
            Err(Failure::TooLong) => vec![4],
        }))
    })
}

struct WavBytes(Vec<u8>);
pub fn copy(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (Ok(word), Some(bytes)) = (input.try_into(), find::<WavBytes>(id)) else { return false; };
    let Ok(offset) = usize::try_from(u64::from_le_bytes(word)) else { return false; };
    let Some(end) = offset.checked_add(output.len()) else { return false; };
    let Some(slice) = bytes.0.get(offset..end) else { return false; };
    output.copy_from_slice(slice);
    true
}
