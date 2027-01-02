#![forbid(unsafe_code)]
#![allow(non_snake_case)]

use telegram_speech_features::{
    AudioWaveform, MAX_BITSTREAM_BYTES, MAX_PEAKS_COUNT, MAX_WAVEFORM_SAMPLES, RMS_THRESHOLD, SubjectSticker,
    is_speaking, make_bitstream, peaks_from_samples, peaks_raw_from_samples, speech_only, speech_rms,
};

#[test]
fn testLayout() {
    let cases = [
        (300, 600, false, 256, 512),
        (300, 600, true, 266, 512),
        (8, 3, true, 512, 205),
        (1, 2000, true, 21, 512),
        (2000, 1, false, 512, 1),
    ];
    for (w, h, outlined, width, height) in cases {
        let sticker = SubjectSticker::new(w, h, 512, outlined);
        assert_eq!(
            [sticker.canvas_width(), sticker.canvas_height(), sticker.inset],
            [width, height, if outlined { 10 } else { 0 }]
        );
    }
    assert_eq!(SubjectSticker::new(6000, 3000, 2560, false).height, 1280);
}

#[test]
fn testOutline() {
    for (width, height) in [(1, 1), (1, 25), (29, 1), (8, 5), (17, 7), (21, 22), (45, 37)] {
        let stride = width * 4 + 3;
        let mut pixels = vec![0_u8; stride * height];
        for y in 0..height {
            pixels[(y + 1) * stride - 1] = 71;
        }
        for (x, y, a) in [(0, 0, 255_u8), (width / 2, height / 2, 127), (width - 1, height - 1, 43)] {
            let i = y * stride + x * 4;
            pixels[i] = a / 2;
            pixels[i + 1] = 0;
            pixels[i + 2] = a;
            pixels[i + 3] = a;
        }
        let mut expected = pixels.clone();
        for y in 0..height {
            for x in 0..width {
                let mut peak: u8 = 0;
                for dy in -10_isize..=10 {
                    let ny = y as isize + dy;
                    if ny < 0 || ny >= height as isize {
                        continue;
                    }
                    for dx in -10_isize..=10 {
                        let nx = x as isize + dx;
                        if nx < 0 || nx >= width as isize || dx * dx + dy * dy > 100 {
                            continue;
                        }
                        let a = pixels[ny as usize * stride + nx as usize * 4 + 3];
                        if a > peak {
                            peak = a;
                        }
                    }
                }
                let i = y * stride + x * 4;
                let white = (f64::from(peak) * (1.0 - f64::from(pixels[i + 3]) / 255.0)).round() as u8;
                for c in i..i + 4 {
                    expected[c] = expected[c].saturating_add(white);
                }
            }
        }
        SubjectSticker::outline(&mut pixels, width, height, stride);
        assert_eq!(pixels, expected);
    }
}

#[test]
fn testInvalidBuffer() {
    let mut pixels = [0_u8, 0, 0, 128];
    for (w, h, stride) in [(0, 1, 4), (1, 1, 0), (1, 1, 3), (1, 2, 4), (usize::MAX, 1, 4), (1, usize::MAX, usize::MAX)]
    {
        SubjectSticker::outline(&mut pixels, w, h, stride);
        assert_eq!(pixels, [0, 0, 0, 128]);
    }
}

#[test]
fn testAudioWaveformPeaksMatchKnownAnswers() {
    let mut ramp = Vec::with_capacity(41 * 2 + 1);
    for i in 0..41_usize {
        ramp.push((i * 7) as u8);
        ramp.push((i % 3) as u8);
    }
    ramp.push(0xEE);

    let mut prefixed = vec![9_u8, 9, 9];
    prefixed.extend_from_slice(&ramp);

    assert_eq!(peaks_raw_from_samples(&[], 5).0, Vec::<u16>::new());
    assert_eq!(peaks_raw_from_samples(&[0x01], 2).0, Vec::<u16>::new());
    assert_eq!(peaks_from_samples(&[], 5), Vec::<f64>::new());
    assert_eq!(peaks_from_samples(&[0x01], 2), Vec::<f64>::new());

    let cases: &[(&[u8], usize, &[u16], u16)] = &[
        (&[0x00, 0x80, 0xFF, 0xFF, 0x01, 0x00, 0x34, 0x12], 3, &[32768, 65535, 4660], 65535),
        (&[1, 0, 2, 0], 4, &[1, 1, 2, 2], 2),
        (&ramp, 6, &[547, 589, 631, 694, 736, 757], 757),
        (&prefixed[3..], 6, &[547, 589, 631, 694, 736, 757], 757),
    ];
    for &(samples, count, expected_peaks, maximum) in cases {
        let (peaks, inverse) = peaks_raw_from_samples(samples, count);
        assert_eq!(peaks.as_slice(), expected_peaks);
        assert_eq!(inverse, 1.0 / 1.0_f64.max(f64::from(maximum)));
        let normalized = AudioWaveform::new(samples.to_vec(), 31).peaks(count);
        let expected_norm: Vec<f64> = expected_peaks.iter().map(|&p| f64::from(p) * inverse).collect();
        assert_eq!(normalized, expected_norm);
    }
    assert!(peaks_from_samples(&ramp, 0).is_empty());
    assert!(peaks_from_samples(&ramp, MAX_PEAKS_COUNT + 1).is_empty());
}

#[test]
fn testBitstreamLimitsAndRoundTrip() {
    let valid_bs: Vec<u8> = (0..100).map(|i| (i * 37 + 11) as u8).collect();
    let wf = AudioWaveform::from_bitstream(&valid_bs, 5);
    assert_eq!(wf.peak, 31);
    assert_eq!(wf.samples.len(), valid_bs.len() * 8 / 5 * 2);
    assert_eq!(wf.make_bitstream(), valid_bs);

    assert!(AudioWaveform::from_bitstream(&valid_bs, 4).samples.is_empty());
    assert!(AudioWaveform::from_bitstream(&vec![0xFF; MAX_BITSTREAM_BYTES + 1], 5).samples.is_empty());
    assert_eq!(
        AudioWaveform::from_bitstream(&vec![0_u8; MAX_BITSTREAM_BYTES], 5).samples.len(),
        MAX_WAVEFORM_SAMPLES * 2
    );

    assert!(make_bitstream(&vec![0_u8; (MAX_WAVEFORM_SAMPLES + 1) * 2], 31).is_empty());
    assert_eq!(make_bitstream(&[0xFF, 0x7F, 0x00, 0x80], 0), vec![0_u8, 0]);
    assert_eq!(make_bitstream(&[0x00, 0x80], 32768), vec![31]);
}

#[test]
fn testSpeechOnlyAndRmsLimitsAndEdgeCases() {
    assert!(speech_only(&[]).is_empty());
    assert_eq!(speech_rms(&[]), 0.0);
    assert!(!is_speaking(&[]));

    let silence = vec![0.0_f32; 4800];
    assert!(speech_only(&silence).is_empty());

    let mut mixed = vec![0.0_f32; 480 * 30];
    for s in &mut mixed[480 * 12..480 * 14] {
        *s = 0.5;
    }
    let extracted = speech_only(&mixed);
    assert_eq!(extracted.len(), (2 + 14) * 480);

    assert!(!is_speaking(&[399.0 / 32768.0; 16]));
    assert!(is_speaking(&[RMS_THRESHOLD; 16]));

    let with_nan = [f32::NAN, 0.5, f32::INFINITY, f32::NEG_INFINITY];
    let _ = speech_only(&with_nan);
    let _ = speech_rms(&with_nan);
    let _ = is_speaking(&with_nan);
}

#[test]
fn testExactBorderDivisionMatches255ForAllPairs() {
    for d in 0..=255_u32 {
        for a in 0..=255_u32 {
            let x = d * (255 - a) + 127;
            assert_eq!((x + 1 + (x >> 8)) >> 8, x / 255);
        }
    }
}

#[test]
fn frames_that_are_no_number_count_as_loud_whatever_their_sign() {
    for damaged in [f32::NAN, -f32::NAN] {
        let mut samples = vec![damaged; 480 * 7];
        samples.extend(vec![0.01_f32; 480 * 45]);
        samples.extend(vec![0.5_f32; 480 * 8]);
        assert_eq!(speech_only(&samples).len(), 480 * 15);
    }
}

#[test]
fn testOutlineChunkBoundariesAndSolidRuns() {
    for (width, height) in [(32, 30), (33, 21), (55, 22), (64, 48)] {
        let stride = width * 4 + 5;
        let mut pixels = vec![0_u8; stride * height];
        for y in 0..height {
            pixels[(y + 1) * stride - 1] = 173;
            for x in 0..width {
                let a = if (12..24).contains(&y) && (8..width.saturating_sub(8)).contains(&x) {
                    255
                } else if y == height - 1 && x % 9 == 0 {
                    91
                } else if y == 0 && x % 11 == 0 {
                    203
                } else if (x * 37 + y * 53) % 19 == 0 {
                    ((x * 13 + y * 29) & 255) as u8
                } else {
                    0
                };
                let i = y * stride + x * 4;
                pixels[i] = a / 2;
                pixels[i + 1] = a / 3;
                pixels[i + 2] = a;
                pixels[i + 3] = a;
            }
        }
        let mut expected = pixels.clone();
        for y in 0..height {
            for x in 0..width {
                let mut peak = 0_u8;
                for dy in -10_isize..=10 {
                    let ny = y as isize + dy;
                    if ny < 0 || ny >= height as isize {
                        continue;
                    }
                    for dx in -10_isize..=10 {
                        let nx = x as isize + dx;
                        if nx < 0 || nx >= width as isize || dx * dx + dy * dy > 100 {
                            continue;
                        }
                        let a = pixels[ny as usize * stride + nx as usize * 4 + 3];
                        if a > peak {
                            peak = a;
                        }
                    }
                }
                let i = y * stride + x * 4;
                let x_val = u16::from(peak) * (255 - u16::from(expected[i + 3])) + 127;
                let white = ((x_val + 1 + (x_val >> 8)) >> 8) as u8;
                for c in i..i + 4 {
                    expected[c] = expected[c].saturating_add(white);
                }
            }
        }
        SubjectSticker::outline(&mut pixels, width, height, stride);
        assert_eq!(pixels, expected, "{width}x{height}");
    }
}
