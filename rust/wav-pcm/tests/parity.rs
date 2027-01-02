mod support;
use telegram_wav_pcm::{Failure, decode_wav};

fn compare_exact(corpus: Vec<support::Case>, golden: &[u8]) -> [usize; 5] {
    let mut at = 0;
    let mut counts = [0usize; 5];
    for (i, c) in corpus.into_iter().enumerate() {
        let kind = golden[at];
        at += 1;
        counts[kind as usize] += 1;
        let result = decode_wav(&c.data, c.extension, c.limits);
        match kind {
            0 => {
                let len = u32::from_le_bytes(golden[at..at + 4].try_into().unwrap()) as usize;
                at += 4;
                assert_eq!(result.unwrap(), golden[at..at + len], "case {i}");
                at += len;
            }
            1 => assert_eq!(result, Err(Failure::Unsupported), "case {i}"),
            2 => assert_eq!(result, Err(Failure::Malformed), "case {i}"),
            3 => assert_eq!(result, Err(Failure::TooLarge), "case {i}"),
            4 => assert_eq!(result, Err(Failure::TooLong), "case {i}"),
            _ => panic!("invalid golden record"),
        }
    }
    assert_eq!(at, golden.len());
    counts
}

#[test]
fn unchanged_swift_wav_oracle() {
    assert_eq!(
        compare_exact(support::corpus(), include_bytes!("swift-golden.bin")),
        [1418, 3372, 6270, 815, 177]
    );
}

#[test]
fn extensible_format_and_signed_limits() {
    assert_eq!(
        compare_exact(
            support::directed_invalid_corpus(),
            include_bytes!("swift-invalid.bin")
        ),
        [14, 47, 36, 7, 18]
    );
}

#[test]
fn large_files_and_all_supported_format_channel_combinations() {
    let cases = support::boundary_corpus();
    let golden = include_str!("swift-boundary.tsv")
        .lines()
        .collect::<Vec<_>>();
    assert_eq!(cases.len(), 306);
    assert_eq!(golden.len(), cases.len());
    let mut accepted = 0;
    for (i, (c, record)) in cases.into_iter().zip(golden).enumerate() {
        match decode_wav(&c.data, c.extension, c.limits) {
            Ok(bytes) => {
                let mut fields = record.split_ascii_whitespace();
                assert_eq!(fields.next(), Some("ok"), "case {i}");
                assert_eq!(
                    fields.next().unwrap().parse::<usize>().unwrap(),
                    bytes.len(),
                    "case {i}"
                );
                let hash = bytes.iter().fold(0xcbf29ce484222325u64, |h, &b| {
                    (h ^ b as u64).wrapping_mul(0x100000001b3)
                });
                assert_eq!(
                    hash,
                    u64::from_str_radix(fields.next().unwrap(), 16).unwrap(),
                    "case {i}"
                );
                assert!(fields.next().is_none());
                accepted += 1;
            }
            Err(Failure::Unsupported) => assert_eq!(record, "unsupported", "case {i}"),
            Err(Failure::Malformed) => assert_eq!(record, "malformed", "case {i}"),
            Err(Failure::TooLarge) => assert_eq!(record, "tooLarge", "case {i}"),
            Err(Failure::TooLong) => assert_eq!(record, "tooLong", "case {i}"),
        }
    }
    assert_eq!(accepted, 300);
}
#[test]
fn riff_size_padding_and_float_extremes() {
    assert_eq!(
        compare_exact(support::extra_corpus(), include_bytes!("swift-extra.bin")),
        [3, 0, 3, 0, 0]
    );
}
#[test]
fn standard_32_mib_file_cap_and_trailing_bytes() {
    assert_eq!(
        compare_exact(
            support::standard_file_cap_corpus(),
            include_bytes!("swift-cap.bin")
        ),
        [2, 0, 0, 1, 0]
    );
}

fn wav(channels: u16, samples: &[i16]) -> Vec<u8> {
    let len = (samples.len() * 2) as u32;
    let mut bytes = b"RIFF".to_vec();
    bytes.extend((36 + len).to_le_bytes());
    bytes.extend(b"WAVEfmt ");
    bytes.extend(16u32.to_le_bytes());
    bytes.extend(1u16.to_le_bytes());
    bytes.extend(channels.to_le_bytes());
    bytes.extend(48000u32.to_le_bytes());
    bytes.extend((96000 * u32::from(channels)).to_le_bytes());
    bytes.extend((2 * channels).to_le_bytes());
    bytes.extend(16u16.to_le_bytes());
    bytes.extend(b"data");
    bytes.extend(len.to_le_bytes());
    bytes.extend(samples.iter().flat_map(|s| s.to_le_bytes()));
    bytes
}

#[test]
fn piped_wave_uses_the_remaining_frames_only_for_paired_unknown_sizes() {
    let limits = telegram_wav_pcm::Limits::PLUGIN;
    let mut file = wav(2, &[0, 0, 955, -955, 1859, -1859]);
    let expected = decode_wav(&file, "wav", limits).unwrap();
    file[4..8].copy_from_slice(&u32::MAX.to_le_bytes());
    assert_eq!(decode_wav(&file, "wav", limits), Err(Failure::Malformed));
    file[40..44].copy_from_slice(&u32::MAX.to_le_bytes());
    assert_eq!(decode_wav(&file, "wav", limits).unwrap(), expected);
    let short = telegram_wav_pcm::Limits { max_payload_bytes: 32, ..limits };
    assert_eq!(decode_wav(&file, "wav", short), Err(Failure::TooLong));
    file.pop();
    assert_eq!(decode_wav(&file, "wav", limits), Err(Failure::Malformed));
    file.truncate(44);
    assert_eq!(decode_wav(&file, "wav", limits), Err(Failure::Malformed));
}

#[test]
fn lame_stdout_uses_paired_sizes_for_unknown_length_pcm() {
    let limits = telegram_wav_pcm::Limits::PLUGIN;
    let mut file = wav(1, &[42, 214, 438, 663]);
    let expected = decode_wav(&file, "wav", limits).unwrap();
    file[4..8].copy_from_slice(&0x8000_0023u32.to_le_bytes());
    assert_eq!(decode_wav(&file, "wav", limits), Err(Failure::Malformed));
    file[40..44].copy_from_slice(&0x7fff_ffffu32.to_le_bytes());
    assert_eq!(decode_wav(&file, "wav", limits).unwrap(), expected);
    let short = telegram_wav_pcm::Limits { max_payload_bytes: 28, ..limits };
    assert_eq!(decode_wav(&file, "wav", short), Err(Failure::TooLong));
    file[4..8].copy_from_slice(&u32::MAX.to_le_bytes());
    assert_eq!(decode_wav(&file, "wav", limits), Err(Failure::Malformed));
    file[4..8].copy_from_slice(&0x8000_0023u32.to_le_bytes());
    file.pop();
    assert_eq!(decode_wav(&file, "wav", limits), Err(Failure::Malformed));
}

#[test]
fn an_odd_number_of_frames_keeps_the_planes_separate() {
    let data = [i16::MIN, 17, -10, 32767, 55, -78];
    for channels in [1, 2] {
        let input = wav(channels, &data);
        let decoded = decode_wav(&input, "wav", telegram_wav_pcm::Limits::STANDARD).unwrap();
        let mut want = Vec::new();
        for channel in 0..channels as usize {
            for &sample in data.iter().skip(channel).step_by(channels as usize) {
                want.extend((sample as f32 / 32768.).to_le_bytes());
            }
        }
        assert_eq!(decoded[16..], want);
    }
}

#[test]
fn sox_stdout_uses_its_placeholder_lengths_for_unknown_length_pcm() {
    let limits = telegram_wav_pcm::Limits::PLUGIN;
    let mut file = wav(1, &[42, 214, 438, 663]);
    let expected = decode_wav(&file, "wav", limits).unwrap();
    file[4..8].copy_from_slice(&0x7fff_f024u32.to_le_bytes());
    assert_eq!(decode_wav(&file, "wav", limits), Err(Failure::Malformed));
    file[40..44].copy_from_slice(&0x7fff_f000u32.to_le_bytes());
    assert_eq!(decode_wav(&file, "wav", limits).unwrap(), expected);
    file.pop();
    assert_eq!(decode_wav(&file, "wav", limits), Err(Failure::Malformed));

    let mut file = wav(1, &[0, 0]);
    file[28..32].copy_from_slice(&144000u32.to_le_bytes());
    file[32..34].copy_from_slice(&3u16.to_le_bytes());
    file[34..36].copy_from_slice(&24u16.to_le_bytes());
    file[40..44].copy_from_slice(&3u32.to_le_bytes());
    file[4..8].copy_from_slice(&40u32.to_le_bytes());
    let expected = decode_wav(&file, "wav", limits).unwrap();
    file[4..8].copy_from_slice(&0x7fff_f024u32.to_le_bytes());
    file[40..44].copy_from_slice(&0x7fff_efffu32.to_le_bytes());
    assert_eq!(decode_wav(&file, "wav", limits).unwrap(), expected);
}
