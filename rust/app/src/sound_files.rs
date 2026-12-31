use loom_audio_payload::{Container, Error, Limits, Pcm, decode_file};
use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_wav_pcm::{Failure, decode_wav};

const PLUGIN: telegram_wav_pcm::Limits = telegram_wav_pcm::Limits::PLUGIN;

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
    if container == Container::Wav {
        return decode_wav(file, "wav", PLUGIN);
    }
    let sound = decode_file(file, Limits::PLUGIN).map_err(failure)?;
    encode(sound.rate as u32, sound.channels as u32, &sound.samples)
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
}
