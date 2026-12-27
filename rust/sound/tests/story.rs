use telegram_sound::StoryWaveform;

#[test]
fn recorded_story_levels() {
    for line in include_str!("story.txt").lines() {
        let (input, output) = line.split_once('|').unwrap();
        let mut blocks = input.split(';');
        let mut wave = StoryWaveform::new(f64::from_bits(blocks.next().unwrap().parse().unwrap())).unwrap();
        for block in blocks {
            let mut fields = block.split_whitespace();
            let time = f64::from_bits(fields.next().unwrap().parse().unwrap());
            let bytes: Vec<u8> = fields.map(|s| s.parse().unwrap()).collect();
            wave.add(&bytes, time);
        }
        let mut expected = [0; 80];
        let mut fields = output.split_whitespace();
        while let Some(index) = fields.next() {
            expected[index.parse::<usize>().unwrap()] = fields.next().unwrap().parse::<u64>().unwrap();
        }
        assert_eq!(wave.levels().map(f64::to_bits), expected, "{line}");
    }
}

#[test]
fn invalid_times_and_partial_samples_do_not_change_peaks() {
    for invalid in [0.0, -1.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        assert!(StoryWaveform::new(invalid).is_none());
    }
    let mut wave = StoryWaveform::new(1.0).unwrap();
    wave.add(&[1, 0], 0.0);
    let before = wave.levels();
    for time in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        wave.add(&[0, 128], time);
    }
    wave.add(&[255], 0.5);
    assert_eq!(wave.levels(), before);
}

#[test]
fn mixed_samples_round_away_from_zero_and_clip_before_taking_the_peak() {
    let mut wave = StoryWaveform::new(0.01).unwrap();
    wave.add_mixed(
        &[0.5 / 32768.0, -1.5 / 32768.0, 1.0, -1.0, 1.5, -2.0, f32::NAN, f32::INFINITY, f32::NEG_INFINITY],
        0.0,
    );
    let mut expected = [0.0; 80];
    for (level, peak) in expected.iter_mut().zip([1, 2, 32767, 32768, 32767, 32768, 32767, 32767, 32768]) {
        *level = f64::from(peak) / 32768.0;
    }
    assert_eq!(wave.levels(), expected);
}
