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
