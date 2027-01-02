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

    const AAC: &[u8] = include_bytes!(
        "../../../packages/TelegramXPC/Tests/AudioDecodeXPCTests/Fixtures/aacStereoM4A.m4a"
    );
    const ALAC: &[u8] = include_bytes!(
        "../../../packages/TelegramXPC/Tests/AudioDecodeXPCTests/Fixtures/alacMonoM4A.m4a"
    );
    const ADTS: &[u8] = include_bytes!(
        "../../../packages/TelegramXPC/Tests/AudioDecodeXPCTests/Fixtures/monoADTS.aac"
    );
    const PCM: &[u8] = include_bytes!(
        "../../../packages/TelegramXPC/Tests/AudioDecodeXPCTests/Fixtures/pcmMonoCAF.caf"
    );
    const CAF: &[u8] = include_bytes!(
        "../../../packages/TelegramXPC/Tests/AudioDecodeXPCTests/Fixtures/alacStereoCAF.caf"
    );
    const BIG_ENDIAN: &[u8] = include_bytes!(
        "../../../packages/TelegramXPC/Tests/AudioDecodeXPCTests/Fixtures/pcmBigEndianCAF.caf"
    );
    const FLOAT: &[u8] = include_bytes!(
        "../../../packages/TelegramXPC/Tests/AudioDecodeXPCTests/Fixtures/floatStereoCAF.caf"
    );

    struct Recording {
        file: &'static [u8],
        extension: &'static str,
        rate: u32,
        tones: &'static [f64],
        frames: std::ops::RangeInclusive<u32>,
    }

    const RECORDINGS: [Recording; 7] = [
        Recording {
            file: AAC,
            extension: "m4a",
            rate: 44100,
            tones: &[440., 660.],
            frames: 13230..=13312,
        },
        Recording {
            file: ALAC,
            extension: "m4a",
            rate: 8000,
            tones: &[440.],
            frames: 1600..=1600,
        },
        Recording {
            file: ADTS,
            extension: "aac",
            rate: 48000,
            tones: &[440.],
            frames: 16384..=16384,
        },
        Recording {
            file: PCM,
            extension: "caf",
            rate: 8000,
            tones: &[440.],
            frames: 1600..=1600,
        },
        Recording {
            file: CAF,
            extension: "caf",
            rate: 11025,
            tones: &[440., 660.],
            frames: 2205..=2205,
        },
        Recording {
            file: BIG_ENDIAN,
            extension: "caf",
            rate: 8000,
            tones: &[440.],
            frames: 1600..=1600,
        },
        Recording {
            file: FLOAT,
            extension: "caf",
            rate: 8000,
            tones: &[440., 660.],
            frames: 800..=800,
        },
    ];

    #[test]
    fn recordings_keep_their_rates_channels_lengths_and_tones() {
        for Recording {
            file,
            extension,
            rate,
            tones,
            frames,
        } in RECORDINGS
        {
            let bytes = decode(&request(extension.as_bytes(), file)).unwrap();
            assert_eq!(
                decode(&request(extension.to_ascii_uppercase().as_bytes(), file)).unwrap(),
                bytes
            );
            let sound = Pcm::parse(&bytes, Limits::PLUGIN).unwrap();
            assert_eq!(sound.sample_rate(), rate);
            assert_eq!(usize::from(sound.channels()), tones.len());
            assert!(
                frames.contains(&sound.frames()),
                "{extension} {}",
                sound.frames()
            );
            let decoded = sound.decode().unwrap();
            for (plane, &tone) in decoded
                .samples
                .chunks_exact(sound.frames() as usize)
                .zip(tones)
            {
                let level = |hz: f64| {
                    let mut real = 0.;
                    let mut imaginary = 0.;
                    for (index, &sample) in plane.iter().enumerate() {
                        let angle = std::f64::consts::TAU * hz * index as f64 / f64::from(rate);
                        real += f64::from(sample) * angle.cos();
                        imaginary += f64::from(sample) * angle.sin();
                    }
                    (real * real + imaginary * imaginary).sqrt() / plane.len() as f64
                };
                let own = level(tone);
                assert!(own > 0.02 && own > level(1000.) * 8., "{extension} {tone}");
            }
        }
    }

    fn patched(file: &[u8], marker: &[u8], offset: usize, replacement: &[u8]) -> Vec<u8> {
        let mut changed = file.to_vec();
        let start = file
            .windows(marker.len())
            .position(|part| part == marker)
            .unwrap()
            + offset;
        changed[start..start + replacement.len()].copy_from_slice(replacement);
        changed
    }

    #[test]
    fn recordings_reject_wrong_extensions_and_unknown_codecs() {
        for Recording {
            file, extension, ..
        } in RECORDINGS
        {
            for name in ["wav", "m4a", "aac", "caf", "mp3", "flac"] {
                if name != extension {
                    assert_eq!(
                        decode(&request(name.as_bytes(), file)),
                        Err(Failure::Unsupported),
                        "{extension} as {name}"
                    );
                }
            }
        }
        for (name, file) in [
            ("m4a", patched(AAC, b"mp4a", 0, b"opus")),
            ("m4a", patched(ALAC, b"alac", 0, b"ulaw")),
            ("caf", patched(CAF, b"alac", 0, b"ulaw")),
        ] {
            assert_eq!(
                decode(&request(name.as_bytes(), &file)),
                Err(Failure::Malformed)
            );
        }
    }

    #[test]
    fn recordings_decode_again_after_every_cut() {
        for Recording {
            file, extension, ..
        } in RECORDINGS
        {
            let read = |length| decode(&request(extension.as_bytes(), &file[..length]));
            let n = file.len();
            let expected = read(n).unwrap();
            assert_eq!(read(0), Err(Failure::TooLarge));
            assert_eq!(read(n - 1), Err(Failure::Malformed));
            for cut in [1, 11, 12, 13, 20, 40, 100, n / 4, n / 2, n * 3 / 4] {
                if let Ok(payload) = read(cut) {
                    assert_eq!(verdict(0, &payload), 0, "{extension} {cut}");
                }
                assert_eq!(read(n).unwrap(), expected);
            }
        }
    }

    fn mutations() -> impl FnMut(usize) -> usize {
        let mut state = 0x9e37_79b9_7f4a_7c15u64;
        move |bound| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            (state % bound as u64) as usize
        }
    }

    #[test]
    fn recordings_with_damaged_bytes_are_refused_or_bounded() {
        let mut next = mutations();
        let extremes = [0, 1, 2, 0x7f, 0x80, 0xff];
        let mut accepted = 0;
        for Recording {
            file, extension, ..
        } in RECORDINGS
        {
            for _ in 0..100 {
                let mut data = file.to_vec();
                for _ in 0..=next(3) {
                    let offset = if next(2) == 0 {
                        next(data.len())
                    } else {
                        next(data.len().min(400))
                    };
                    data[offset] = if next(2) == 0 {
                        extremes[next(extremes.len())]
                    } else {
                        next(256) as u8
                    };
                }
                if let Ok(payload) = decode(&request(extension.as_bytes(), &data)) {
                    assert_eq!(verdict(0, &payload), 0, "{extension}");
                    accepted += 1;
                }
            }
        }
        assert!(accepted > 0 && accepted < RECORDINGS.len() * 100);
    }

    #[test]
    fn recordings_reject_long_streams_wrong_rates_channels_and_empty_frames() {
        assert_eq!(
            decode(&request(b"aac", &ADTS.repeat(200))),
            Err(Failure::TooLong)
        );
        for rate in [192001f64, 7000.] {
            let bad = patched(PCM, b"desc", 12, &rate.to_be_bytes());
            assert_eq!(decode(&request(b"caf", &bad)), Err(Failure::Malformed));
        }
        for channels in [6u32, 9] {
            let bad = patched(PCM, b"desc", 36, &channels.to_be_bytes());
            assert_eq!(decode(&request(b"caf", &bad)), Err(Failure::Malformed));
        }
        let mut empty = ADTS.to_vec();
        empty[3] &= 0xfc;
        empty[4] = 0;
        empty[5] &= 0x1f;
        assert_eq!(decode(&request(b"aac", &empty)), Err(Failure::Malformed));
    }

    fn waveform(
        frames: usize,
        channels: u16,
        rate: u32,
        bits: u16,
        float: bool,
        extensible: bool,
    ) -> (Vec<u8>, Vec<f32>) {
        let width = usize::from(bits / 8);
        let mut data = Vec::new();
        let mut expected = vec![0.; frames * usize::from(channels)];
        for frame in 0..frames {
            for channel in 0..usize::from(channels) {
                let value = ((frame * (channel + 1)) as f64 * 0.17).sin()
                    * if frame % 7 == 0 { 1. } else { 0.6 };
                expected[channel * frames + frame] = if float {
                    if bits == 32 {
                        data.extend((value as f32).to_le_bytes());
                    } else {
                        data.extend(value.to_le_bytes());
                    }
                    value as f32
                } else {
                    let scale = f64::from(1u32 << (bits - 1));
                    let level = (value * scale).round().clamp(-scale, scale - 1.);
                    let word = level as i64 + if bits == 8 { 128 } else { 0 };
                    data.extend(&word.to_le_bytes()[..width]);
                    (level / scale) as f32
                };
            }
        }
        let tag: u16 = if float { 3 } else { 1 };
        let align = channels * bits / 8;
        let mut file = b"RIFF\0\0\0\0WAVEfmt ".to_vec();
        file.extend(if extensible { 40u32 } else { 16 }.to_le_bytes());
        file.extend(if extensible { 0xfffe } else { tag }.to_le_bytes());
        file.extend(channels.to_le_bytes());
        file.extend(rate.to_le_bytes());
        file.extend((rate * u32::from(align)).to_le_bytes());
        file.extend(align.to_le_bytes());
        file.extend(bits.to_le_bytes());
        if extensible {
            file.extend(22u16.to_le_bytes());
            file.extend(bits.to_le_bytes());
            file.extend(if channels == 1 { 4u32 } else { 3 }.to_le_bytes());
            file.extend(u32::from(tag).to_le_bytes());
            file.extend([0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71]);
        }
        file.extend(b"LIST\x03\0\0\0\x01\x02\x03\0data");
        file.extend((data.len() as u32).to_le_bytes());
        file.extend(data);
        if file.len() % 2 != 0 {
            file.push(0);
        }
        let size = (file.len() - 8) as u32;
        file[4..8].copy_from_slice(&size.to_le_bytes());
        (file, expected)
    }

    #[test]
    fn waveforms_keep_every_sample_in_its_plane() {
        for (bits, float) in [
            (8, false),
            (16, false),
            (24, false),
            (32, false),
            (32, true),
            (64, true),
        ] {
            for (channels, rate, extensible) in
                [(1, 8000, false), (2, 44100, false), (2, 48000, true)]
            {
                let (file, expected) = waveform(5001, channels, rate, bits, float, extensible);
                let bytes = decode(&request(b"WAV", &file)).unwrap();
                let header = [
                    &b"TGA1\x01\0"[..],
                    &channels.to_le_bytes(),
                    &rate.to_le_bytes(),
                    &5001u32.to_le_bytes(),
                ]
                .concat();
                assert_eq!(&bytes[..16], header);
                assert_eq!(bytes.len(), 16 + expected.len() * 4);
                for (sample, value) in bytes[16..].as_chunks::<4>().0.iter().zip(expected) {
                    assert_eq!(
                        f32::from_le_bytes(*sample),
                        value,
                        "{bits} {float} {channels}"
                    );
                }
            }
        }
    }

    #[test]
    fn waveforms_with_mutations_are_rejected_or_in_range() {
        let seeds = [
            (1, 16, false, false),
            (2, 24, false, true),
            (2, 32, true, false),
        ]
        .map(|(channels, bits, float, extensible)| {
            waveform(40, channels, 8000, bits, float, extensible).0
        });
        let mut next = mutations();
        let extremes = [0, 1, 2, 0x7f, 0x80, 0xff];
        let mut accepted = 0;
        for i in 0..6000 {
            let mut data = seeds[i % seeds.len()].clone();
            for _ in 0..=next(3) {
                let offset = if next(3) == 0 {
                    next(data.len())
                } else {
                    4 + next(80)
                };
                data[offset] = if next(2) == 0 {
                    extremes[next(extremes.len())]
                } else {
                    next(256) as u8
                };
            }
            if next(4) == 0 {
                data.truncate(12 + next(data.len() - 12));
            }
            if let Ok(bytes) = decode(&request(b"wav", &data)) {
                let (samples, remainder) = bytes[16..].as_chunks::<4>();
                assert!(!samples.is_empty() && remainder.is_empty());
                assert!(
                    samples
                        .iter()
                        .all(|&sample| f32::from_le_bytes(sample).abs() <= 4.)
                );
                accepted += 1;
            }
        }
        assert!(accepted > 0 && accepted < 6000);
    }

    #[test]
    fn synthetic_files_respect_format_duration_and_actual_extent() {
        let wav = |file: &[u8]| decode(&request(b"wav", file));
        let script = [&b"#!/bin/sh\n"[..], &[0; 64]].concat();
        assert_eq!(wav(&script), Err(Failure::Unsupported));
        let mut mulaw = wave(8000, &[0x7f; 8000]);
        mulaw[20] = 7;
        mulaw[28..32].copy_from_slice(&8000u32.to_le_bytes());
        mulaw[32] = 1;
        mulaw[34] = 8;
        assert_eq!(wav(&mulaw), Err(Failure::Unsupported));
        let fake = [&b"\0\0\0\x18ftypM4A "[..], &[0x41; 200]].concat();
        assert!(decode(&request(b"m4a", &fake)).is_err());
        let pattern: Vec<_> = (0..4000).map(|i| (i * 31) as u8).collect();
        assert!(wav(&wave(8000, &pattern)).is_ok());
        let long = wave(8000, &vec![0; 8000 * 2 * 61]);
        assert!(long.len() < 2 << 20);
        assert_eq!(wav(&long), Err(Failure::TooLong));
        let mut short = wave(8000, &[0; 16000]);
        short[4..8].copy_from_slice(&20u32.to_le_bytes());
        short[40..44].copy_from_slice(&0xffff_fff0u32.to_le_bytes());
        if let Ok(bytes) = wav(&short) {
            let sound = Pcm::parse(&bytes, Limits::PLUGIN).unwrap();
            assert!(f64::from(sound.frames()) / f64::from(sound.sample_rate()) <= 1.01);
        }
    }
}
