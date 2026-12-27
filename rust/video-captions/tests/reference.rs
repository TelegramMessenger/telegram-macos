mod corpus;

fn compare(suite: &str, expected: &str, count: usize) {
    let answers: Vec<_> = expected.lines().collect();
    assert_eq!(answers.len(), count);
    for (seed, line) in answers.into_iter().enumerate() {
        let (recorded_seed, digest) = line.split_once(' ').expect("seed and digest");
        assert_eq!(recorded_seed.parse::<usize>().unwrap(), seed);
        let actual = corpus::evaluate(suite, seed as u64, false).unwrap();
        assert!(actual.bytes.is_empty());
        assert_eq!(
            actual.hash,
            u64::from_str_radix(digest, 16).unwrap(),
            "{suite}, seed {seed}"
        );
    }
}

#[test]
fn audio_windows_match_swift() {
    compare("windows", include_str!("answers/windows.txt"), 1024);
}

#[test]
fn pcm_matches_swift_across_blocks_and_discontinuities() {
    compare("pcm", include_str!("answers/pcm.txt"), 4096);
}

#[test]
fn cuts_samples_and_kept_words_match_swift() {
    compare("chunks", include_str!("answers/chunks.txt"), 1024);
}

#[test]
fn line_ranges_times_and_text_match_swift() {
    compare("lines", include_str!("answers/lines.txt"), 2048);
}
