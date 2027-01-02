//! The cases and answers of `RecorderPCMTests.swift` and `LinearPCM16ResamplerTests.swift`.
use telegram_voice_pcm::*;

#[test]
fn equal_rate_byte_packets_share_the_pending_sample() {
    use telegram_voice_pcm::{LinearResampler, pcm16_bytes, pcm16_samples};
    for rate in [-1, 0, 1, 16_000, 48_000, i64::from(i32::MAX) + 1] {
        let mut actual = LinearResampler::new(rate, rate);
        let mut reference = LinearResampler::new(rate, rate);
        for n in 0..40 {
            let bytes: Vec<_> = (0..n).map(|x| (x * 137 + n) as u8).collect();
            let expected = reference.resample(&pcm16_samples(&bytes));
            if n % 5 == 0 {
                assert_eq!(actual.resample(&pcm16_samples(&bytes)), expected);
            } else {
                assert_eq!(actual.resample_bytes(&bytes), pcm16_bytes(&expected));
            }
        }
    }
}

#[test]
fn upsampler_draws_lines_between_neighbours_across_calls() {
    let mut up = Upsampler::new(16_000).unwrap();
    assert_eq!(up.resample(&pcm16_bytes(&[0, 30])), pcm16_bytes(&[0, 10, 20]));
    assert_eq!(up.resample(&pcm16_bytes(&[-30])), pcm16_bytes(&[30, 10, -10]));
    assert_eq!(up.finish(), pcm16_bytes(&[-30, -30, -30]));
    assert!(up.finish().is_empty());
    let mut half = Upsampler::new(24_000).unwrap();
    assert_eq!(half.resample(&pcm16_bytes(&[-3, 0])), pcm16_bytes(&[-3, -1]));
    assert!(Upsampler::new(44_100).is_none());
}

#[test]
fn keeping_the_full_waveform_still_resets_the_partial_peak() {
    use telegram_voice_pcm::WaveformMeter;
    let mut meter = WaveformMeter {
        samples: vec![4, 3, 2, 1], peak: 12, peak_count: 7, mic_level_peak: 20, mic_level_peak_count: 8,
    };
    meter.trim(-0.2, 1.2);
    assert_eq!(meter.samples, [4, 3, 2, 1]);
    assert_eq!((meter.peak, meter.peak_count), (0, 0));
    assert_eq!((meter.mic_level_peak, meter.mic_level_peak_count), (20, 8));
    meter.trim(0.25, 0.75);
    assert_eq!(meter.samples, [3, 2]);
    meter.trim(1.0, 0.0);
    assert!(meter.samples.is_empty());
}

#[test]
fn linear_resampler_rounds_away_from_zero_and_refuses_bad_rates() {
    let mut double = LinearResampler::new(1, 2);
    assert_eq!(double.resample(&[0, 3, -3]), [0, 2, 3, 0]);
    assert!(LinearResampler::new(0, 48_000).resample(&[1, 2]).is_empty());
    assert!(LinearResampler::new(48_000, 1 << 31).resample(&[1, 2]).is_empty());
}

#[test]
fn meter_keeps_one_peak_in_a_hundred_samples() {
    let mut meter = WaveformMeter::default();
    let levels = meter.consume(&pcm16_bytes(&[i16::MIN; 1_200]));
    assert_eq!(meter.samples, [i16::MAX; 12]);
    assert_eq!(levels, [32767.0 / 4000.0]);
    meter.trim(f64::NAN, 1.0);
    assert!(meter.samples.is_empty());
}

#[test]
fn waveform_is_cut_at_the_ceiling() {
    let source: Vec<i16> = (0..100).collect();
    let (bytes, peak) = display_waveform(&source, 10).unwrap();
    assert_eq!((pcm16_samples(&bytes)[9], peak), (99, 2500));
    assert!(display_waveform(&[], 10).is_none());
    assert!(display_waveform(&[0, 0], 10).is_none());
    assert!(display_waveform(&[100], 0).is_none());
}

#[test]
fn encoder_packet_takes_only_what_is_missing() {
    let mut packet = vec![0; ENCODER_PACKET_BYTES - 1];
    let mut offset = 1;
    assert!(fill_encoder_packet(&mut packet, &[7, 8, 9], &mut offset));
    assert_eq!((offset, packet.last()), (2, Some(&8)));
}

#[test]
fn aligned_samples_keep_the_same_delay_at_every_packet_boundary() {
    let source = [i16::MIN, 3, -9, i16::MAX, 0, -21, 17, 81, -2, 1, 0];
    for step in [1, 2, 3, 6] {
        let expected: Vec<_> = source[..source.len() - 1].iter().step_by(step).copied().collect();
        for split in 0..=source.len() {
            let mut converter = LinearResampler::new(8000 * step as i64, 8000);
            let mut got = converter.resample(&source[..split]);
            got.extend(converter.resample(&[]));
            got.extend(converter.resample(&source[split..]));
            assert_eq!(got, expected, "{step} {split}");
        }
    }
}

#[test]
fn waveform_peaks_follow_floor_boundaries() {
    use telegram_voice_pcm::{display_waveform, pcm16_samples};
    let data: Vec<i16> = (0..131).map(|i| (i * 7891) as i16).collect();
    for n in 1..=data.len() {
        for count in 1..=n + 2 {
            let bins = count.min(n);
            let peaks: Vec<_> = (0..bins).map(|i| {
                data[i * n / bins..(i + 1) * n / bins].iter().copied().fold(0, i16::max)
            }).collect();
            let result = display_waveform(&data[..n], count as i64);
            if peaks.iter().all(|&p| p == 0) {
                assert!(result.is_none());
            } else {
                let (bytes, limit) = result.unwrap();
                assert_eq!(pcm16_samples(&bytes), peaks.iter().map(|p| (*p).min(limit as i16)).collect::<Vec<_>>());
            }
        }
    }
}

fn naive_resample(input_rate: i64, output_rate: i64, packets: &[&[i16]]) -> Vec<i16> {
    let mut phase = 0i64;
    let mut previous = None;
    let mut output = Vec::new();
    for packet in packets {
        let Some(&first) = packet.first() else { continue };
        let mut from = previous.unwrap_or(first);
        let rest = &packet[usize::from(previous.is_none())..];
        for &to in rest {
            while phase < output_rate {
                let value = i64::from(from) * (output_rate - phase) + i64::from(to) * phase;
                let magnitude = value.unsigned_abs() + output_rate as u64 / 2;
                let quotient = magnitude / output_rate as u64;
                output.push(if value < 0 { -(quotient as i64) } else { quotient as i64 } as i16);
                phase += input_rate;
            }
            phase -= output_rate;
            from = to;
        }
        previous = Some(from);
    }
    output
}

#[test]
fn reduced_reciprocal_resampler_matches_naive_division() {
    let source: Vec<i16> = (0..120)
        .map(|i| match i % 7 {
            0 => i16::MIN,
            1 => i16::MAX,
            2 => -1,
            3 => 1,
            4 => 0,
            _ => (i * 5713 - 20_000) as i16,
        })
        .collect();
    let pairs = [
        (44_100, 48_000),
        (48_000, 44_100),
        (16_000, 44_100),
        (44_100, 16_000),
        (44_100, 192_000),
        (192_000, 44_100),
        (44_101, 48_007),
        (1, 2),
        (2, 3),
        (3, 2),
        (3, 9),
        (5, 9),
        (2, 131_068),
        (2, 131_069),
        (131_068, 131_067),
        (131_069, 131_068),
    ];
    for (input_rate, output_rate) in pairs {
        let short = &source[..16];
        let full = naive_resample(input_rate, output_rate, &[short]);
        for split in [0, 1, 3, 7, 15, 16] {
            let mut converter = LinearResampler::new(input_rate, output_rate);
            let mut actual = converter.resample(&short[..split]);
            actual.extend(converter.resample(&[]));
            actual.extend(converter.resample(&short[split..]));
            assert_eq!(actual, full, "{input_rate}->{output_rate} split {split}");
        }
        let mut converter = LinearResampler::new(input_rate, output_rate);
        assert_eq!(
            converter.resample(&source),
            naive_resample(input_rate, output_rate, &[&source]),
            "{input_rate}->{output_rate}"
        );
    }
    let mut big = LinearResampler::new(1, 131_068);
    assert_eq!(
        big.resample(&[i16::MIN, i16::MAX, i16::MIN]),
        naive_resample(1, 131_068, &[&[i16::MIN, i16::MAX, i16::MIN]])
    );
    let mut extreme = LinearResampler::new(i64::from(i32::MAX), 3);
    assert_eq!(
        extreme.resample(&source),
        naive_resample(i64::from(i32::MAX), 3, &[&source])
    );
}
