use std::f64::consts::PI;
use telegram_sound::{Capture, Message, PACKET_BYTES, Rate};

fn bytes(samples: &[i16]) -> Vec<u8> {
    samples.iter().flat_map(|sample| sample.to_le_bytes()).collect()
}

fn samples(raw: &[u8]) -> Vec<i16> {
    raw.as_chunks::<2>().0.iter().map(|&pair| i16::from_le_bytes(pair)).collect()
}

fn upsample(chunks: &[&[u8]], sample_rate: i64) -> Vec<u8> {
    let mut capture = Capture::default();
    capture.set_rate(sample_rate);
    let mut out = Vec::new();
    for chunk in chunks {
        capture.receive(chunk, &mut out);
    }
    capture.finish_rate(&mut out);
    out.extend_from_slice(capture.held());
    out
}

#[test]
fn final_packet_is_written_at_its_true_length_before_end() {
    for count in [0, 1, 959, 960, 961, 1919, 1920, 1921] {
        let input: Vec<u8> = (0..count * 2).map(|i| i as u8).collect();
        let mut capture = Capture::default();
        let mut written = Vec::new();
        capture.consume(&input, &mut written);
        assert_eq!(written.len() % PACKET_BYTES, 0);
        let tail = capture.held().to_vec();
        assert_eq!(tail.len(), input.len() % PACKET_BYTES);
        written.extend_from_slice(&tail);
        capture.clear_pending();
        assert_eq!(written, input);
        assert!(capture.held().is_empty());
    }
}

#[test]
fn rejected_tail_is_retained_until_cleared() {
    let mut capture = Capture::default();
    let mut out = Vec::new();
    capture.consume(&[3, 5], &mut out);
    assert!(out.is_empty());
    assert_eq!(capture.held(), &[3, 5]);
    assert_eq!(capture.held(), &[3, 5]);
    capture.clear_pending();
    assert!(capture.held().is_empty());
}

#[test]
fn upsampling_from_16k_interpolates_in_sample_order() {
    let output = upsample(&[&bytes(&[1000, -2000, 32767, -32768, 7])], 16_000);
    assert_eq!(
        samples(&output),
        [1000, 0, -1000, -2000, 9589, 21178, 32767, 10922, -10923, -32768, -21843, -10918, 7, 7, 7]
    );
}

#[test]
fn upsampling_from_24k_interpolates_the_midpoint() {
    let output = upsample(&[&bytes(&[1000, -2000, 32767, -32768, 7])], 24_000);
    assert_eq!(samples(&output), [1000, -500, -2000, 15383, 32767, 0, -32768, -16380, 7, 7]);
}

#[test]
fn upsampling_interpolates_across_callback_boundaries() {
    let first = bytes(&[0]);
    let second = bytes(&[1000]);
    assert_eq!(samples(&upsample(&[&first, &second], 24_000)), [0, 500, 1000, 1000]);
    assert_eq!(samples(&upsample(&[&first, &second], 16_000)), [0, 333, 666, 1000, 1000, 1000]);
}

#[test]
fn converted_sound_and_message_frames_keep_the_bytes_of_the_simple_form() {
    let mut seed = 0x2545_f491_4f6c_dd1du64;
    let mut random = move |below: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed >> 16) as usize % below
    };
    for _ in 0..3000 {
        let rate = [8_000, 16_000, 24_000, 32_000, 44_100, 96_000][random(6)];
        let mut capture = Capture::default();
        capture.set_rate(rate);
        let mut simple = Rate::new(rate).unwrap();
        let (mut got, mut expected) = (Vec::new(), Vec::new());
        for _ in 0..random(5) {
            let length = [0, 1, 2, 3, 882, 1921, random(6000)][random(7)];
            let input: Vec<u8> = (0..length).map(|_| random(256) as u8).collect();
            capture.receive(&input, &mut got);
            if input.len() >= 2 {
                let mut sound = vec![0; simple.room(&input)];
                let written = simple.convert(&input, &mut sound).unwrap();
                expected.extend(bytes(&sound[..written]));
            }
        }
        got.extend_from_slice(capture.held());
        assert_eq!(got, expected);

        let mut message = Message::new(1, 312, "test", &mut Vec::new());
        let (mut frames, mut sound) = (Vec::new(), Vec::new());
        for _ in 0..random(5) {
            let length = [0, 1, 959, 960, 961, random(3000)][random(6)];
            let piece: Vec<i16> = (0..length).map(|_| random(65_536) as u16 as i16).collect();
            assert!(message.take_frames(&bytes(&piece), &mut frames));
            sound.extend(piece);
        }
        let whole = sound.len() / 960 * 960;
        assert_eq!(frames, bytes(&sound[..whole]));
        let mut last = sound[whole..].to_vec();
        last.resize((sound.len() + 312).div_ceil(960) * 960, 0);
        frames.clear();
        assert_eq!(message.take_finish_frames(&mut frames), Some(false));
        assert_eq!(frames, bytes(&last));
    }
}

#[test]
fn upsampling_is_independent_of_how_the_samples_are_split() {
    let input = [1000i16, -2000, i16::MAX, i16::MIN, -7, 31];
    for sample_rate in [16_000, 24_000] {
        let whole_bytes = bytes(&input);
        let whole = upsample(&[&whole_bytes], sample_rate);
        for split in 0..=input.len() {
            let head = bytes(&input[..split]);
            let tail = bytes(&input[split..]);
            assert_eq!(upsample(&[&head, &[], &tail], sample_rate), whole);
        }
        let singles: Vec<Vec<u8>> = input.iter().map(|&s| bytes(&[s])).collect();
        let slices: Vec<&[u8]> = singles.iter().map(Vec::as_slice).collect();
        assert_eq!(upsample(&slices, sample_rate), whole);
    }
}

#[test]
fn upsampling_handles_empty_odd_and_unchanged_rates() {
    assert_eq!(upsample(&[&[]], 16_000), []);
    assert_eq!(upsample(&[&[0x10]], 24_000), []);
    let odd = [bytes(&[5]), vec![0x7f]].concat();
    assert_eq!(upsample(&[&odd], 24_000), bytes(&[5, 5]));
    let direct = bytes(&[10, -20, 30]);
    assert_eq!(upsample(&[&direct], 48_000), direct);
    assert_eq!(upsample(&[&direct], 0), []);
    let large_samples: Vec<i16> = (0..100_000).map(|i| (i as i16).wrapping_mul(37)).collect();
    let large = bytes(&large_samples);
    assert_eq!(upsample(&[&large], 16_000).len(), large.len() * 3);
}

#[test]
fn upsampling_finishes_exactly_one_packet_and_resets_between_capture_segments() {
    for sample_rate in [16_000i64, 24_000] {
        let ratio = (48_000 / sample_rate) as usize;
        let input_count = PACKET_BYTES / (ratio * 2);
        let mut input_samples = vec![-800i16; input_count - 1];
        input_samples.push(1000);
        let input = bytes(&input_samples);
        let mut capture = Capture::default();
        capture.set_rate(sample_rate);
        let mut packets = Vec::new();
        capture.receive(&input, &mut packets);
        assert!(packets.is_empty());
        assert_eq!(capture.held().len(), PACKET_BYTES - ratio * 2);

        capture.finish_rate(&mut packets);
        assert_eq!(packets.len(), PACKET_BYTES);
        assert!(capture.held().is_empty());
        assert_eq!(packets, upsample(&[&input], sample_rate));

        packets.clear();
        capture.finish_rate(&mut packets);
        assert!(packets.is_empty());
        assert!(capture.held().is_empty());

        capture.receive(&bytes(&[3000]), &mut packets);
        assert!(packets.is_empty());
        assert!(capture.held().is_empty());
        capture.finish_rate(&mut packets);
        assert!(packets.is_empty());
        assert_eq!(capture.held(), bytes(&vec![3000; ratio]));
    }
}

#[test]
fn upsampling_can_finish_a_tap_without_ending_capture() {
    for sample_rate in [16_000i64, 24_000] {
        let mut capture = Capture::default();
        capture.set_rate(sample_rate);
        let first = bytes(&[0, -1000]);
        let second = bytes(&[1000]);
        let mut packets = Vec::new();
        capture.receive(&first, &mut packets);
        let tap = [packets.as_slice(), &capture.tap_tail()].concat();
        assert_eq!(tap, upsample(&[&first], sample_rate));
        capture.receive(&second, &mut packets);
        capture.finish_rate(&mut packets);
        let full = [packets.as_slice(), capture.held()].concat();
        assert_eq!(full, upsample(&[&[first.as_slice(), second.as_slice()].concat()], sample_rate));
    }
}

#[test]
fn encoder_packets_split_oversized_input_and_keep_the_remainder() {
    let input = vec![3u8; 5000];
    let mut capture = Capture::default();
    let mut packets = Vec::new();
    capture.consume(&input, &mut packets);
    assert_eq!(packets.len(), 2 * PACKET_BYTES);
    assert_eq!(capture.held().len(), 5000 - 2 * 1920);
}

#[test]
fn encoder_packet_ignores_empty_input() {
    let mut capture = Capture::default();
    let mut packets = Vec::new();
    capture.consume(&[9], &mut packets);
    capture.consume(&[], &mut packets);
    assert!(packets.is_empty());
    assert_eq!(capture.held(), &[9]);
}

#[test]
fn waveform_meter_matches_the_base_recorder_output() {
    let pattern: Vec<i16> = (0..1920).map(|i| ((i * 7919) % 30_000 - 15_000) as i16).collect();
    let mut capture = Capture::default();
    let mut levels = Vec::new();
    capture.meter(&bytes(&pattern[..960]), |level| levels.push(level));
    capture.meter(&bytes(&pattern[960..]), |level| levels.push(level));
    assert_eq!(
        capture.peaks(),
        [
            15000, 14957, 14789, 14918, 14793, 14961, 14836, 14996, 14879, 14953, 14922, 14910, 14965, 14867, 14992,
            14883, 14949, 14926, 14906
        ]
    );
    assert_eq!(levels, [3.75]);
    assert_eq!(capture.peak_count(), 20);
}

#[test]
fn waveform_meter_maps_the_minimum_sample_to_the_maximum_and_ignores_an_odd_byte() {
    let mut capture = Capture::default();
    let mut input = bytes(&[i16::MIN; 100]);
    input.push(0xff);
    capture.meter(&input, |_| {});
    assert_eq!(capture.peaks(), [i16::MAX]);
    capture.meter(&[], |_| {});
    assert_eq!(capture.peaks(), [i16::MAX]);
}

#[test]
fn one_second_at_44100_becomes_one_second_at_48000_across_uneven_buffers() {
    let sine = |rate: usize| -> Vec<i16> {
        (0..rate).map(|i| (10_000.0 * (2.0 * PI * 440.0 * i as f64 / rate as f64).sin()) as i16).collect()
    };
    let input = sine(44_100);
    let mut cursor = 0;
    let mut capture = Capture::default();
    capture.set_rate(44_100);
    let mut output_bytes = Vec::new();
    while cursor < input.len() {
        for size in [512, 471, 1024, 3, 1, 256] {
            if cursor >= input.len() {
                break;
            }
            let end = (cursor + size).min(input.len());
            capture.receive(&bytes(&input[cursor..end]), &mut output_bytes);
            cursor = end;
        }
    }
    output_bytes.extend_from_slice(capture.held());
    let output = samples(&output_bytes);
    assert_eq!(output.len(), 47_999);
    let expected = sine(48_000);
    assert!(output.iter().zip(&expected).all(|(&a, &b)| (i32::from(a) - i32::from(b)).abs() <= 16));
}

#[test]
fn twenty_milliseconds_fill_exactly_one_encoder_packet_across_callbacks() {
    let input: Vec<i16> = (0..=882).map(|i| (i as i16 - 441) * 20).collect();
    let expected: Vec<i16> = (0..960).map(|i| ((i as f64 - 480.0) * 147.0 / 8.0).round() as i16).collect();
    for size in [1, 147, 441, 512, input.len()] {
        let mut capture = Capture::default();
        capture.set_rate(44_100);
        let mut output_bytes = Vec::new();
        for chunk in input.chunks(size) {
            capture.receive(&bytes(chunk), &mut output_bytes);
        }
        assert_eq!(output_bytes.len(), PACKET_BYTES, "size {size}");
        assert!(capture.held().is_empty(), "size {size}");
        assert_eq!(samples(&output_bytes), expected, "size {size}");
    }
}

#[test]
fn waveform_samples_are_little_endian() {
    assert_eq!(bytes(&[1, -1, i16::MIN, i16::MAX]), [1, 0, 0xff, 0xff, 0, 0x80, 0xff, 0x7f]);
    assert!(bytes(&[]).is_empty());
}

#[test]
fn bytes_are_little_endian_signed_16() {
    let mut rate = Rate::new(48_000).unwrap();
    let input = [0x10, 0x00, 0xF0, 0xFF, 0x00, 0x80];
    let mut output = vec![0i16; rate.room(&input)];
    let written = rate.convert(&input, &mut output).unwrap();
    assert_eq!(bytes(&output[..written]), [0x10, 0x00, 0xF0, 0xFF]);
}

#[test]
fn trim_planning_stored_part_and_throttle_rules() {
    assert_eq!(Capture::plan_trim(false, 0.2, 0.8, 1.0), 0);
    assert_eq!(Capture::plan_trim(true, 0.0, 1.0, 0.0), 0);
    assert_eq!(Capture::plan_trim(true, f64::NAN, 1.0, 1.0), 0);
    assert_eq!(Capture::plan_trim(true, -0.1, 0.5, 1.0), 0);
    assert_eq!(Capture::plan_trim(true, 0.5, 0.5, 1.0), 0);
    assert_eq!(Capture::plan_trim(true, 0.2, 1.1, 1.0), 0);
    assert_eq!(Capture::plan_trim(true, 0.0, 1.0, 1.0), 1);
    assert_eq!(Capture::plan_trim(true, 0.2, 0.8, 1.0), 2);

    let mut capture = Capture::default();
    let loud = bytes(&[4000i16; 1200]);
    let (levels, report) = capture.meter_and_throttle(&loud, 10.0, false);
    assert_eq!(levels, vec![1.0]);
    assert!(report);
    let (_, report_soon) = capture.meter_and_throttle(&loud, 10.05, false);
    assert!(!report_soon);
    let (_, report_later) = capture.meter_and_throttle(&loud, 10.11, false);
    assert!(report_later);
    let (_, report_paused) = capture.meter_and_throttle(&loud, 11.0, true);
    assert!(!report_paused);
    capture.reset_timestamp();
    let (_, report_after_reset) = capture.meter_and_throttle(&loud, 10.12, false);
    assert!(report_after_reset);

    assert_eq!(capture.effective_duration(2.5), 2.5);
    assert!(!capture.keep_stored(0.0, 2.5));
    assert!(!capture.keep_stored(3.0, 2.5));
    assert!(!capture.keep_stored(f64::NAN, 2.5));
    assert!(capture.keep_stored(1.25, 2.5));
    assert_eq!(capture.effective_duration(2.5), 1.25);

    capture.trim_range(0.25, 0.75, 1.0);
    assert!(capture.waveform(10).is_some());
}
