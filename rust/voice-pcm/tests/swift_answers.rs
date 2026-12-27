//! The cases and answers of `RecorderPCMTests.swift` and `LinearPCM16ResamplerTests.swift`.
use telegram_voice_pcm::*;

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
