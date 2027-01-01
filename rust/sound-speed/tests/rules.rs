use std::f64::consts::TAU;
use telegram_sound_speed::{Progress, SoundSpeed, apply_gain};

fn pcm(samples: impl IntoIterator<Item = i16>) -> Vec<u8> {
    samples.into_iter().flat_map(i16::to_le_bytes).collect()
}

fn samples(bytes: &[u8]) -> impl Iterator<Item = i16> + '_ {
    bytes.as_chunks::<2>().0.iter().copied().map(i16::from_le_bytes)
}

fn sine(from: usize, frames: usize, rate: usize, channels: usize, amplitude: f64) -> Vec<u8> {
    pcm((from..from + frames).flat_map(|frame| {
        let sample = (amplitude * (TAU * 440.0 * frame as f64 / rate as f64).sin()).round() as i16;
        std::iter::repeat_n(sample, channels)
    }))
}

fn peak(samples: &[i16]) -> u16 {
    samples.iter().map(|sample| sample.unsigned_abs()).max().unwrap_or_default()
}

fn pitch(samples: &[i16], rate: usize) -> f64 {
    let crossings = samples.windows(2).filter(|pair| pair[0] < 0 && pair[1] >= 0).count();
    crossings as f64 * rate as f64 / samples.len() as f64
}

struct Player {
    sound: SoundSpeed,
    rate: usize,
    channels: usize,
    fed: usize,
}

impl Player {
    fn new(rate: usize, channels: usize) -> Self {
        Self { sound: SoundSpeed::new(rate, channels).unwrap(), rate, channels, fed: 0 }
    }

    fn play(&mut self, frames: usize, speed: f64, gain: f32, amplitude: f64) -> Vec<i16> {
        let frame = 2 * self.channels;
        let mut output = vec![0xff; frames * frame];
        let wanted = self.sound.input_len(output.len(), speed);
        let input = sine(self.fed, wanted / frame, self.rate, self.channels, amplitude);
        let progress = self.sound.render(&input, &mut output, speed, gain);
        assert_eq!(progress, Progress { taken: wanted, made: output.len() });
        self.fed += progress.taken / frame;
        samples(&output).step_by(self.channels).collect()
    }
}

#[test]
fn gain_scales_rounds_and_clips_whole_samples() {
    let input = [0, 1, -1, 1_000, -1_000, 20_000, -20_000];
    let cases = [
        (1.0, input),
        (0.5, [0, 1, -1, 500, -500, 10_000, -10_000]),
        (2.0, [0, 2, -2, 2_000, -2_000, i16::MAX, i16::MIN]),
        (12.0, [0, 4, -4, 4_000, -4_000, i16::MAX, i16::MIN]),
        (0.0, [0; 7]),
        (-1.0, [0; 7]),
        (f32::NAN, [0; 7]),
        (f32::INFINITY, [0; 7]),
        (f32::NEG_INFINITY, [0; 7]),
    ];
    for (gain, want) in cases {
        let mut bytes = pcm(input);
        bytes.push(0xa7);
        apply_gain(&mut bytes, gain);
        assert_eq!(samples(&bytes).collect::<Vec<_>>(), want, "gain={gain}");
        assert_eq!(bytes.last(), Some(&0xa7));
    }
}

#[test]
fn windows_stereo_preserves_pitch_and_consumes_at_the_requested_rate() {
    for speed in [0.2, 0.5, 1.5, 2.0] {
        let mut player = Player::new(44_100, 2);
        let heard: Vec<_> = (0..200).flat_map(|_| player.play(882, speed, 1.0, 18_000.0)).collect();
        let ratio = player.fed as f64 / (heard.len() as f64 * speed);
        assert!(ratio > 0.94 && ratio < 1.08, "speed={speed}, ratio={ratio}");
        let steady = &heard[2_000..];
        assert!((14_001..=22_000).contains(&peak(steady)), "speed={speed}");
        assert!((pitch(steady, 44_100) - 440.0).abs() <= 25.0, "speed={speed}");
    }
}

#[test]
fn opposite_stereo_polarity_keeps_pitch_even_with_rounding_noise() {
    for speed in [1.5, 2.0] {
        for noise in [0, 1] {
            check_opposite_stereo(speed, noise);
        }
    }
}

fn check_opposite_stereo(speed: f64, noise: i16) {
    let mut sound = SoundSpeed::new(44_100, 2).unwrap();
    let mut mono = Player::new(44_100, 1);
    let mut expected = Vec::new();
    let mut left = Vec::new();
    let mut output = vec![0; 882 * 4];
    for _ in 0..50 {
        let wanted = sound.input_len(output.len(), speed);
        let tone = sine(mono.fed, wanted / 4, 44_100, 1, 18_000.0);
        let input = pcm(samples(&tone).enumerate().flat_map(|(i, sample)| {
            let error = if i % 3 == 0 { noise } else { -noise };
            [sample, -sample + error]
        }));
        let progress = sound.render(&input, &mut output, speed, 1.0);
        assert_eq!(progress, Progress { taken: wanted, made: output.len() });
        let right = samples(&output).skip(1).step_by(2);
        assert!(samples(&output).step_by(2).zip(right).all(|(l, r)| (l + r).abs() <= 2 * noise));
        left.extend(samples(&output).step_by(2));
        expected.extend(mono.play(882, speed, 1.0, 18_000.0));
    }
    let hz = pitch(&left[2_000..], 44_100);
    assert!((hz - 440.0).abs() < 5.0, "{hz} Hz");
    assert!(left == expected);
}

#[test]
fn switches_from_stretch_to_unity_then_half_gain() {
    let mut player = Player::new(44_100, 2);
    player.play(882, 1.5, 1.0, 16_000.0);
    player.play(882, 1.0, 1.0, 16_000.0);
    let quiet = player.play(882, 1.0, 0.5, 16_000.0);
    assert!((7_001..=9_000).contains(&peak(&quiet)));
}

#[test]
fn going_back_to_unity_makes_no_jump_in_the_wave() {
    for channels in [1, 2] {
        for speed in [0.5, 1.2, 1.5, 2.0] {
            for buffers in 1..=8 {
                let mut player = Player::new(48_000, channels);
                let last = (0..buffers).map(|_| player.play(960, speed, 1.0, 16_000.0)).last().unwrap()[959];
                let mut heard = vec![last];
                heard.extend((0..2).flat_map(|_| player.play(960, 1.0, 1.0, 16_000.0)));
                let jump = heard.windows(2).map(|pair| pair[0].abs_diff(pair[1])).max().unwrap();
                assert!(jump < 1_000, "speed={speed}, buffers={buffers}, jump={jump}");
            }
        }
    }
}

#[test]
fn mono_at_48_khz_keeps_pitch_and_reset_drops_old_sound() {
    let mut player = Player::new(48_000, 1);
    let heard: Vec<_> = (0..30).flat_map(|_| player.play(960, 1.5, 1.0, 18_000.0)).collect();
    assert!((pitch(&heard[2_000..], 48_000) - 440.0).abs() <= 25.0);
    player.sound.reset();
    for _ in 0..8 {
        assert!(player.play(960, 1.5, 1.0, 0.0).into_iter().all(|sample| sample == 0));
    }
}

#[test]
fn extremes_use_the_same_speed_as_the_swift_limits() {
    for (speed, limit) in [
        (f64::NAN, 1.0),
        (f64::INFINITY, 1.0),
        (f64::NEG_INFINITY, 1.0),
        (-2.0, 1.0),
        (0.0, 1.0),
        (0.05, 0.2),
        (12.0, 4.0),
    ] {
        let mut actual = Player::new(48_000, 1);
        let mut expected = Player::new(48_000, 1);
        for frames in [960, 479, 1, 960] {
            assert_eq!(actual.play(frames, speed, 1.0, 18_000.0), expected.play(frames, limit, 1.0, 18_000.0));
            assert_eq!(actual.fed, expected.fed, "speed={speed}");
        }
    }
}

#[test]
fn linux_renders_complete_grains_and_hands_back_surplus() {
    let mut stream = SoundSpeed::new(48_000, 1).unwrap();
    let mut playback = stream.clone();
    let mut output = vec![0xff; 960 * 2 + 1];
    let speed = 1.5;
    let wanted = stream.input_len(output.len(), speed);
    let input = pcm(std::iter::repeat_n(8_000, wanted / 2 + 10));

    assert_eq!(stream.render(&input[..959 * 2 + 1], &mut output, speed, 1.0), Progress::default());
    assert!(output.iter().all(|&byte| byte == 0));

    let partial = stream.render(&input[..wanted - 1], &mut output, speed, 1.0);
    assert_eq!(partial, Progress { taken: 960 * 2, made: 480 * 2 });
    assert!(samples(&output[..partial.made]).all(|sample| sample == 8_000));
    assert!(output[partial.made..].iter().all(|&byte| byte == 0));
    let mut rest = vec![0xff; output.len() - partial.made];
    let finished = stream.render(&input[partial.taken..], &mut rest, speed, 1.0);
    output[partial.made..].copy_from_slice(&rest);

    let mut full = vec![0xff; output.len()];
    let progress = playback.render(&input, &mut full, speed, 1.0);
    assert_eq!(progress, Progress { taken: wanted, made: full.len() - 1 });
    assert_eq!(partial.taken + finished.taken, progress.taken);
    assert_eq!(partial.made + finished.made, progress.made);
    assert_eq!(output, full);
    assert!(samples(&full).all(|sample| (7_999..=8_001).contains(&sample)));
    assert_eq!(full.last(), Some(&0));
}

#[test]
fn linux_can_render_at_a_new_speed_after_requesting_input() {
    let mut queued = SoundSpeed::new(48_000, 2).unwrap();
    let mut reference = queued.clone();
    let mut output = vec![0xff; 960 * 4];
    let old_request = queued.input_len(output.len(), 0.5);
    let new_request = reference.input_len(output.len(), 2.0);
    assert!(old_request < new_request);
    let input = pcm((0..new_request / 2).map(|index| ((index % 19) as i16 - 9) * 1_000));

    let partial = queued.render(&input[..old_request], &mut output, 2.0, 1.0);
    assert_eq!(partial, Progress { taken: 960 * 4, made: 480 * 4 });
    assert!(output[partial.made..].iter().all(|&byte| byte == 0));
    let rest = queued.render(&input[partial.taken..], &mut output[partial.made..], 2.0, 1.0);
    assert_eq!(partial.taken + rest.taken, new_request);
    assert_eq!(partial.made + rest.made, output.len());

    let mut expected = vec![0xff; output.len()];
    assert_eq!(reference.render(&input, &mut expected, 2.0, 1.0), Progress { taken: new_request, made: output.len() });
    assert_eq!(output, expected);
}

#[test]
fn linux_unity_uses_only_complete_frames_even_when_short_or_odd() {
    let mut stream = SoundSpeed::new(44_100, 2).unwrap();
    let input = [1, 2, 3, 4, 5, 6, 7];
    let mut output = [0xff; 11];
    assert_eq!(stream.input_len(output.len(), 1.0), 8);
    assert_eq!(stream.render(&input, &mut output, 1.0, 1.0), Progress { taken: 4, made: 4 });
    assert_eq!(output, [1, 2, 3, 4, 0, 0, 0, 0, 0, 0, 0]);
}

#[test]
fn accepts_only_pcm_formats_supported_by_the_players() {
    for rate in [4_000, 44_100, 48_000, 192_000] {
        for channels in [1, 2] {
            assert!(SoundSpeed::new(rate, channels).is_some());
        }
    }
    for (rate, channels) in [(3_999, 1), (192_001, 2), (44_100, 0), (48_000, 3), (usize::MAX, 2)] {
        assert!(SoundSpeed::new(rate, channels).is_none());
    }
}
