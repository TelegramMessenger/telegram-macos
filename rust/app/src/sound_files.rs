use loom_audio_payload::{Container, Error, Limits, Payload, Pcm, decode_file};
use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_media_mix::Resampler;
use telegram_wav_pcm::{Failure, decode_wav};

const PLUGIN: telegram_wav_pcm::Limits = telegram_wav_pcm::Limits::PLUGIN;
const OUTPUT_RATE: i64 = PLUGIN.max_sample_rate;
const SOURCE_RATE: i64 = 192_000;
const SOURCE_CHANNELS: i64 = 8;
const CHUNK: usize = 4096;
const WAVE: telegram_wav_pcm::Limits = telegram_wav_pcm::Limits {
    max_sample_rate: SOURCE_RATE,
    max_channels: SOURCE_CHANNELS,
    ..PLUGIN
};
const SOURCE: Limits = Limits {
    max_sample_rate: SOURCE_RATE,
    max_channels: SOURCE_CHANNELS,
    max_payload_bytes: 16 + 60 * SOURCE_RATE * 2 * 4,
    high_efficiency_core: true,
    ..Limits::PLUGIN
};
const LAYOUTS: [&[u8]; 6] = [
    b"LRC",
    b"LRlr",
    b"LRClr",
    b"LRC-lr",
    b"LRC-clr",
    b"LRC-lrlr",
];

pub fn payload(mode: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| (mode == 0).then(|| decode(input).unwrap_or_else(|failure| vec![code(failure)])))
}

pub fn check(mode: u64, input: &[u8], output: &mut [u8]) -> bool {
    let [verdict] = output else { return false };
    *verdict = match mode {
        0 => Pcm::parse(input, Limits::PLUGIN)
            .err()
            .map_or(0, |error| code(failure(error))),
        1 => match container(input) {
            Ok((Container::Wav, _)) => 5,
            Ok((Container::Caf, _)) => 6,
            Ok((Container::M4a, _)) => 7,
            Ok((Container::Aac, _)) => 8,
            Err(failure) => code(failure),
        },
        _ => return false,
    };
    true
}

fn code(failure: Failure) -> u8 {
    match failure {
        Failure::Unsupported => 1,
        Failure::Malformed => 2,
        Failure::TooLarge => 3,
        Failure::TooLong => 4,
    }
}

fn failure(error: Error) -> Failure {
    if error == Error::LimitExceeded {
        Failure::TooLong
    } else {
        Failure::Malformed
    }
}

fn container(input: &[u8]) -> Result<(Container, &[u8]), Failure> {
    let (count, rest) = input.split_first().ok_or(Failure::Unsupported)?;
    let (name, file) = rest
        .split_at_checked(usize::from(*count))
        .ok_or(Failure::Unsupported)?;
    let name = std::str::from_utf8(name).map_err(|_| Failure::Unsupported)?;
    let declared = Container::from_extension(name).ok_or(Failure::Unsupported)?;
    if file.is_empty() || file.len() as i64 > PLUGIN.max_file_bytes {
        return Err(Failure::TooLarge);
    }
    if !Container::matches_extension(file, name) {
        return Err(Failure::Unsupported);
    }
    Ok((declared, file))
}

fn decode(input: &[u8]) -> Result<Vec<u8>, Failure> {
    let (container, file) = container(input)?;
    let sound = if container == Container::Wav {
        let payload = decode_wav(file, "wav", WAVE)?;
        if Pcm::parse(&payload, Limits::PLUGIN).is_ok() {
            return Ok(payload);
        }
        let sound = Pcm::parse(&payload, SOURCE).and_then(|sound| sound.decode());
        sound.map_err(failure)?
    } else {
        decode_file(file, SOURCE).map_err(failure)?
    };
    convert(sound)
}

fn convert(sound: Payload) -> Result<Vec<u8>, Failure> {
    let rate = sound.rate.min(OUTPUT_RATE);
    let channels = sound.channels.min(PLUGIN.max_channels) as usize;
    let mut samples = sound.samples;
    if sound.channels > PLUGIN.max_channels {
        samples = fold(&samples, sound.channels as usize)?;
    }
    if sound.rate > OUTPUT_RATE {
        samples = resample(&samples, channels, sound.rate as u32)?;
    }
    encode(rate as u32, channels as u32, &samples)
}

fn weights(role: u8) -> [f32; 2] {
    const HALF_POWER: f32 = std::f32::consts::FRAC_1_SQRT_2;
    match role {
        b'L' => [1., 0.],
        b'R' => [0., 1.],
        b'C' => [HALF_POWER, HALF_POWER],
        b'l' => [HALF_POWER, 0.],
        b'r' => [0., HALF_POWER],
        b'c' => [0.5, 0.5],
        _ => [0., 0.],
    }
}

fn fold(samples: &[f32], channels: usize) -> Result<Vec<f32>, Failure> {
    let layout = channels.checked_sub(3).and_then(|index| LAYOUTS.get(index));
    let layout = layout.ok_or(Failure::Unsupported)?;
    let frames = samples.len() / channels;
    let mut stereo = vec![0.; frames * 2];
    for (side, output) in stereo.chunks_exact_mut(frames.max(1)).enumerate() {
        let total: f32 = layout.iter().map(|&role| weights(role)[side]).sum();
        for (plane, &role) in samples.chunks_exact(frames.max(1)).zip(*layout) {
            let weight = weights(role)[side] / total;
            for (value, sample) in output.iter_mut().zip(plane) {
                if sample.is_finite() {
                    *value += sample * weight;
                }
            }
        }
    }
    Ok(stereo)
}

fn resample(samples: &[f32], channels: usize, rate: u32) -> Result<Vec<f32>, Failure> {
    let mut resampler = Resampler::new(rate, OUTPUT_RATE as u32).ok_or(Failure::Unsupported)?;
    let frames = samples.len() / channels;
    let length = (frames as u64 * OUTPUT_RATE as u64 + u64::from(rate) / 2) / u64::from(rate);
    let length = usize::try_from(length).map_err(|_| Failure::TooLong)?;
    let mut output = vec![0.; length * channels];
    let (left, right) = samples.split_at(frames);
    let right = if channels == 2 { right } else { left };
    let mut written = 0;
    let mut store = |chunk: &mut Vec<[f32; 2]>| {
        for (side, plane) in output.chunks_exact_mut(length.max(1)).enumerate() {
            for (value, frame) in plane.iter_mut().skip(written).zip(chunk.iter()) {
                *value = frame[side];
            }
        }
        written += chunk.len();
        chunk.clear();
    };
    let mut input = Vec::with_capacity(CHUNK);
    let mut chunk = Vec::new();
    for (left, right) in left.chunks(CHUNK).zip(right.chunks(CHUNK)) {
        input.clear();
        input.extend(left.iter().zip(right).map(|(&left, &right)| [left, right]));
        resampler.write(&input, &mut chunk);
        store(&mut chunk);
    }
    resampler.finish(&mut chunk);
    store(&mut chunk);
    Ok(output)
}

fn encode(rate: u32, channels: u32, samples: &[f32]) -> Result<Vec<u8>, Failure> {
    let frames = samples
        .len()
        .checked_div(channels as usize)
        .ok_or(Failure::Malformed)?;
    let mut words = Vec::with_capacity(samples.len() + 4);
    words.extend([
        *b"TGA1",
        [1, 0, channels as u8, 0],
        rate.to_le_bytes(),
        (frames as u32).to_le_bytes(),
    ]);
    words.extend(samples.iter().map(|sample| {
        let sample = if sample.is_finite() {
            sample.clamp(-4., 4.)
        } else {
            0.
        };
        sample.to_le_bytes()
    }));
    let payload = words.into_flattened();
    Pcm::parse(&payload, Limits::PLUGIN).map_err(failure)?;
    Ok(payload)
}

#[cfg(test)]
mod tests {
    use super::*;

    const HEAD: &[u8] = b"TGA1\x01\0\x01\0\x40\x1f\0\0\x02\0\0\0";

    fn request(name: &[u8], file: &[u8]) -> Vec<u8> {
        [&[name.len() as u8], name, file].concat()
    }

    fn wave(rate: u32, samples: &[u8]) -> Vec<u8> {
        let size = samples.len() as u32;
        let mut file = [
            b"RIFF",
            &(36 + size).to_le_bytes(),
            b"WAVEfmt \x10\0\0\0\x01\0\x01\0".as_slice(),
        ]
        .concat();
        file.extend([rate, rate * 2].map(u32::to_le_bytes).as_flattened());
        file.extend(b"\x02\0\x10\0data");
        file.extend(size.to_le_bytes());
        file.extend(samples);
        file
    }

    fn verdict(mode: u64, input: &[u8]) -> u8 {
        let mut out = [9];
        assert!(check(mode, input, &mut out));
        out[0]
    }

    fn pcm(rate: u32, channels: u16, samples: &[i16]) -> Vec<u8> {
        let size = samples.len() as u32 * 2;
        let head = [
            &b"RIFF"[..],
            &(36 + size).to_le_bytes(),
            b"WAVEfmt \x10\0\0\0\x01\0",
            &channels.to_le_bytes(),
        ];
        let mut file = head.concat();
        file.extend(
            [rate, rate * u32::from(channels) * 2]
                .map(u32::to_le_bytes)
                .as_flattened(),
        );
        file.extend([channels * 2, 16].map(u16::to_le_bytes).as_flattened());
        file.extend(b"data");
        file.extend(size.to_le_bytes());
        file.extend(samples.iter().flat_map(|sample| sample.to_le_bytes()));
        file
    }

    fn sine(index: usize, rate: u32) -> f32 {
        (index as f32 * 1000. * std::f32::consts::TAU / rate as f32).sin() * 0.5
    }

    fn planes(file: &[u8]) -> (u32, u8, Vec<f32>) {
        let payload = decode(&request(b"wav", file)).unwrap();
        let sound = Pcm::parse(&payload, Limits::PLUGIN).unwrap();
        (
            sound.sample_rate(),
            sound.channels(),
            sound.decode().unwrap().samples,
        )
    }

    #[test]
    fn a_tone_above_the_output_rate_keeps_its_pitch_its_start_and_its_length() {
        for (rate, frames, length) in [
            (96_000, 9_601, 4_801),
            (192_000, 19_201, 4_800),
            (88_200, 44_100, 24_000),
            (48_001, 48_001, 48_000),
        ] {
            let tone: Vec<_> = (0..frames)
                .flat_map(|i| {
                    let sample = (sine(i, rate) * 32768.) as i16;
                    [sample, -sample]
                })
                .collect();
            let (out_rate, channels, samples) = planes(&pcm(rate, 2, &tone));
            assert_eq!(
                (out_rate, channels, samples.len()),
                (48_000, 2, length * 2),
                "{rate}"
            );
            let (left, right) = samples.split_at(length);
            for i in 200..length - 200 {
                assert!((left[i] - sine(i, 48_000)).abs() < 0.002, "{rate} {i}");
                assert_eq!(right[i], -left[i], "{rate} {i}");
            }
        }
    }

    #[test]
    fn a_rate_up_to_the_output_rate_is_left_as_it_is() {
        for rate in [8_000, 44_100, 48_000] {
            let (out_rate, _, samples) = planes(&pcm(rate, 1, &[16_384, -32_768, 8_192]));
            assert_eq!((out_rate, samples), (rate, vec![0.5, -1., 0.25]));
        }
    }

    #[test]
    fn more_than_two_channels_are_mixed_down_without_clipping() {
        for (count, layout) in (3..=8).zip(LAYOUTS) {
            assert_eq!(layout.len(), count);
            let loud = vec![i16::MIN; count * 4];
            let (_, channels, samples) = planes(&pcm(48_000, count as u16, &loud));
            assert_eq!(channels, 2);
            assert!(
                samples.iter().all(|&value| (value + 1.).abs() < 1e-6),
                "{count} {samples:?}"
            );
            for source in 0..count {
                let mut one = vec![0; count];
                one[source] = 16_384;
                let (_, _, samples) = planes(&pcm(48_000, count as u16, &one));
                let heard = [samples[0] > 0., samples[1] > 0.];
                let expected = weights(layout[source]).map(|weight| weight > 0.);
                assert_eq!(heard, expected, "{count} {source}");
            }
        }
        let mut surround = vec![0; 6];
        surround[2] = 16_384;
        let (_, _, samples) = planes(&pcm(48_000, 6, &surround));
        let centre =
            0.5 * std::f32::consts::FRAC_1_SQRT_2 / (1. + 2. * std::f32::consts::FRAC_1_SQRT_2);
        assert!(
            samples.iter().all(|value| (value - centre).abs() < 1e-6),
            "{samples:?}"
        );
        let (rate, channels, samples) = planes(&pcm(192_000, 8, &vec![8_192; 8 * 1_920]));
        assert_eq!((rate, channels, samples.len()), (48_000, 2, 960));
        assert!((samples[240] - 0.25).abs() < 0.001);
    }

    #[test]
    fn a_source_past_a_limit_or_with_a_damaged_header_is_refused() {
        let refused = |rate, channels, frames: usize| {
            let file = pcm(rate, channels, &vec![0; frames * usize::from(channels)]);
            decode(&request(b"wav", &file)).err()
        };
        for (rate, channels) in [(8_000, 1), (192_000, 1), (192_000, 8), (48_000, 8)] {
            assert_eq!(refused(rate, channels, 192), None, "{rate} {channels}");
        }
        for (rate, channels) in [(7_999, 1), (192_001, 1), (48_000, 0), (48_000, 9)] {
            assert_eq!(
                refused(rate, channels, 192),
                Some(Failure::Malformed),
                "{rate} {channels}"
            );
        }
        assert_eq!(refused(8_000, 1, 480_000), None);
        assert_eq!(refused(8_000, 1, 480_001), Some(Failure::TooLong));
        let mut largest = pcm(192_000, 2, &vec![0; ((2 << 20) - 44) / 2]);
        assert_eq!(largest.len(), 2 << 20);
        assert!(decode(&request(b"wav", &largest)).is_ok());
        largest.push(0);
        assert_eq!(decode(&request(b"wav", &largest)), Err(Failure::TooLarge));
        let file = pcm(96_000, 6, &[0; 60]);
        for (offset, byte) in [(16, 15), (20, 7), (22, 5), (32, 1), (34, 12), (40, 200)] {
            let mut damaged = file.clone();
            damaged[offset] = byte;
            assert!(decode(&request(b"wav", &damaged)).is_err(), "{offset}");
        }
    }

    #[test]
    fn a_file_is_decoded_only_under_its_own_name_and_within_the_limits() {
        let file = wave(8000, &[0, 0x40, 0, 0x80]);
        let samples = [0.5f32, -1.].map(f32::to_le_bytes);
        let payload = [HEAD, samples.as_flattened()].concat();
        assert_eq!(decode(&request(b"wav", &file)), Ok(payload.clone()));
        assert_eq!(decode(&request(b"WAV", &file)), Ok(payload));
        for name in [&b"caf"[..], b"mp3", b"", b"wavwavwav", b"\xff\xff"] {
            assert_eq!(
                decode(&request(name, &file)),
                Err(Failure::Unsupported),
                "{name:?}"
            );
        }
        for broken in [&b""[..], b"\x03", b"\xffwav"] {
            assert_eq!(decode(broken), Err(Failure::Unsupported));
        }
        assert_eq!(decode(&request(b"wav", b"")), Err(Failure::TooLarge));
        assert_eq!(
            decode(&request(b"wav", &vec![0; (2 << 20) + 1])),
            Err(Failure::TooLarge)
        );
        assert_eq!(
            decode(&request(b"wav", &file[..46])),
            Err(Failure::Malformed)
        );
        assert_eq!(
            decode(&request(b"wav", &wave(8000, &vec![0; 8000 * 2 * 60 + 2]))),
            Err(Failure::TooLong)
        );
        let caf = [&b"caff\0\x01"[..], &[0; 64]].concat();
        assert_eq!(decode(&request(b"caf", &caf)), Err(Failure::Malformed));
        let kinds = [
            (&b"wav"[..], file, 5),
            (b"caf", caf, 6),
            (b"m4a", b"\0\0\0\x18ftypM4A ".to_vec(), 7),
            (b"aac", [&[255, 0xf1, 0x50][..], &[0; 9]].concat(), 8),
        ];
        for (name, file, kind) in &kinds {
            for (other, _, _) in &kinds {
                assert_eq!(
                    verdict(1, &request(other, file)),
                    if name == other { *kind } else { 1 }
                );
            }
        }
    }

    #[test]
    fn samples_become_a_payload_with_every_one_in_range() {
        let samples = [f32::NAN, f32::INFINITY, -9., 9., 0.5, -0.25];
        let payload = encode(8000, 2, &samples).unwrap();
        let expected = [0f32, 0., -4., 4., 0.5, -0.25].map(f32::to_le_bytes);
        assert_eq!(&payload[..16], b"TGA1\x01\0\x02\0\x40\x1f\0\0\x03\0\0\0");
        assert_eq!(&payload[16..], expected.as_flattened());
        assert_eq!(verdict(0, &payload), 0);
        for (rate, channels, count) in [
            (8000, 1, 0),
            (8000, 0, 2),
            (8000, 2, 3),
            (8000, 3, 3),
            (7999, 1, 1),
            (48001, 1, 1),
        ] {
            let refused = encode(rate, channels, &vec![0.; count]);
            assert_eq!(
                refused,
                Err(Failure::Malformed),
                "{rate} {channels} {count}"
            );
        }
        assert_eq!(encode(8000, 1, &vec![0.; 480_001]), Err(Failure::TooLong));
    }

    #[test]
    fn a_reply_is_accepted_only_as_a_whole_payload_within_the_limits() {
        let valid = [HEAD, &[0; 8]].concat();
        let mut nan = valid.clone();
        nan[16..20].copy_from_slice(&f32::NAN.to_le_bytes());
        let mut long = [HEAD, &vec![0; 8000 * 61 * 4]].concat();
        long[12..16].copy_from_slice(&(8000 * 61u32).to_le_bytes());
        assert_eq!(
            [&valid, &nan, &long].map(|bytes| verdict(0, bytes)),
            [0, 2, 4]
        );
        for broken in [
            &b""[..],
            &[1, 2, 3],
            &valid[..23],
            &[&valid[..], &[0]].concat(),
        ] {
            assert_eq!(verdict(0, broken), 2);
        }
        assert!(!check(2, &valid, &mut [0]) && !check(0, &valid, &mut []));
    }

    #[test]
    fn an_add_on_sound_marked_high_efficiency_plays_its_core() {
        let chunk =
            |name: &[u8], body: &[u8]| [name, &(body.len() as u64).to_be_bytes(), body].concat();
        let description = [
            &44100f64.to_be_bytes()[..],
            b"aac \0\0\0\0\0\0\0\0\0\0\x04\0\0\0\0\x01\0\0\0\0",
        ]
        .concat();
        let cookie = [
            &[3, 22, 0, 0, 0, 4, 19, 0x40, 0x15][..],
            &[0; 11],
            &[5, 4, 0x2a, 0x09, 0x88, 0],
        ]
        .concat();
        let table = [
            &2u64.to_be_bytes()[..],
            &2048u64.to_be_bytes(),
            &[0; 8],
            &[4, 4],
        ]
        .concat();
        let file = [
            &b"caff\0\x01\0\0"[..],
            &chunk(b"desc", &description),
            &chunk(b"kuki", &cookie),
            &chunk(b"pakt", &table),
            &chunk(b"data", &[0, 0, 0, 0, 0, 0, 0, 7, 0, 0, 0, 7]),
        ]
        .concat();
        let payload = decode(&request(b"caf", &file)).unwrap();
        let sound = Pcm::parse(&payload, Limits::PLUGIN).unwrap();
        assert_eq!(
            (sound.sample_rate(), sound.channels(), sound.frames()),
            (44_100, 1, 2048)
        );
        assert!(decode_file(&file, Limits::PLUGIN).is_err());
    }
}
