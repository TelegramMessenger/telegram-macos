#![forbid(unsafe_code)]

use telegram_media_mix::{Color, Matrix, Order, Resampler, Size, Track, Transform, Turn, place};

struct Random(u32);

impl Random {
    fn byte(&mut self) -> u8 {
        self.0 = self.0.wrapping_mul(1664525).wrapping_add(1013904223);
        (self.0 >> 24) as u8
    }

    fn sample(&mut self) -> f32 {
        (f32::from(self.byte()) - 128.0) / 128.0
    }
}

fn bytes(line: &str) -> Vec<u8> {
    (0..line.len()).step_by(2).map(|i| u8::from_str_radix(&line[i..i + 2], 16).unwrap()).collect()
}

fn bits(data: &[f32]) -> Vec<u8> {
    data.iter().flat_map(|v| v.to_le_bytes()).collect()
}

#[test]
fn recorded_swift_buffers() {
    let mut random = Random(4716);
    let mut answers = include_str!("swift.txt").lines();
    for (a, b, count) in [
        (44100, 48000, 91),
        (48000, 44100, 89),
        (8000, 192000, 3),
        (192000, 8000, 37),
        (47999, 48000, 93),
        (44100, 44100, 2),
        (8000, 16000, 0),
    ] {
        let input: Vec<_> = (0..count).map(|_| [random.sample(), random.sample()]).collect();
        let expected = bytes(answers.next().unwrap());
        for cut in 0..=count {
            let mut r = Resampler::new(a, b).unwrap();
            let mut out = Vec::new();
            r.write(&input[..cut], &mut out);
            r.write(&[], &mut out);
            r.write(&input[cut..], &mut out);
            r.finish(&mut out);
            assert_eq!(bits(out.as_flattened()), expected, "{a} to {b}, cut {cut}");
        }
    }

    for channels in [1, 2] {
        for rate in [48000, 44100, 96000] {
            let mut tracks = Vec::new();
            for (i, volume) in [0.3, 0.7, 0.125, 0.93].into_iter().enumerate() {
                let n = 1 + i % 2;
                let mut samples = vec![0.0; (78 + i) * n];
                for (start, count) in [(3 + i, 23), (33 + i, 45)] {
                    for v in &mut samples[start * n..(start + count) * n] {
                        *v = random.sample();
                    }
                }
                tracks.push((Track::new(rate, 48000, n, channels).unwrap(), samples, volume));
            }
            let expected = bytes(answers.next().unwrap());
            for block in 1..=83 {
                let mut out = vec![0.0; 83 * channels];
                for (i, chunk) in out.chunks_mut(block * channels).enumerate() {
                    for (track, samples, volume) in &tracks {
                        assert!(track.add(samples, 0, i * block, 0.0, *volume, chunk));
                    }
                }
                assert_eq!(bits(&out), expected, "{channels} channels, {rate} Hz, block {block}");
            }
        }
    }

    for i in 0..40 {
        let mut edge = |max| usize::from(random.byte() % max) + 1;
        let size = Size { width: edge(24), height: edge(24) };
        let target = Size { width: edge(17), height: edge(17) };
        let data: Vec<_> = (0..size.bytes().unwrap()).map(|_| random.byte()).collect();
        let (w, h) = (size.width as f64, size.height as f64);
        let (x, y) = (target.width as f64, target.height as f64);
        let (matrix, translation) = match i % 4 {
            0 => ([x / w, 0.0, 0.0, y / h], [0.0, 0.0]),
            1 => ([0.0, y / w, -x / h, 0.0], [x, 0.0]),
            2 => ([-x / w, 0.0, 0.0, -y / h], [x, y]),
            _ => ([0.0, -y / w, x / h, 0.0], [0.0, y]),
        };
        let expected = answers.next().unwrap();
        assert_eq!(
            place(&data, size, target, Transform { matrix, translation }),
            (expected != "-").then(|| bytes(expected)),
            "frame {i}: {w}x{h} to {x}x{y}"
        );
    }
    let special = [f32::NAN, f32::NEG_INFINITY, -0.0, f32::INFINITY, f32::from_bits(1)];
    for gain in [0.5, f32::NAN] {
        let track = Track::new(48000, 48000, 1, 1).unwrap();
        let mut out = [0.0; 9];
        assert!(track.add(&special, 2, 0, 0.0, gain, &mut out));
        assert_eq!(bits(&out), bytes(answers.next().unwrap()));
    }
    let mut r = Resampler::new(44100, 48000).unwrap();
    let mut output = Vec::new();
    r.write(&[[f32::NAN, 0.0], [1.0, -1.0]], &mut output);
    r.finish(&mut output);
    assert_eq!(bits(output.as_flattened()), bytes(answers.next().unwrap()));
    let crop = Transform { matrix: [1.0, 0.0, 0.0, 1.0], translation: [-2.0, -1.0] };
    let input: Vec<_> = (0..59).collect();
    let result = place(&input, Size { width: 7, height: 5 }, Size { width: 3, height: 3 }, crop);
    assert_eq!(result.unwrap(), bytes(answers.next().unwrap()));
    assert!(answers.next().is_none());
}

#[test]
fn silence_gaps_and_nonfinite_samples() {
    let track = Track::new(48000, 48000, 1, 2).unwrap();
    let mut output = [0.0; 12];
    assert!(track.add(&[f32::NAN], 0, 0, 0.0, 0.0, &mut output));
    assert!(track.add(&[1.0, f32::INFINITY, f32::NAN], 2, 0, 0.0, 0.5, &mut output));
    assert_eq!(&output[..8], &[0.0, 0.0, 0.0, 0.0, 0.5, 0.5, f32::INFINITY, f32::INFINITY]);
    assert!(output[8].is_nan() && output[9].is_nan());
    assert_eq!(&output[10..], &[0.0, 0.0]);
    let mut r = Resampler::new(44100, 48000).unwrap();
    let mut out = Vec::new();
    for _ in 0..441 {
        r.write(&[[0.0; 2]], &mut out);
    }
    r.finish(&mut out);
    assert_eq!(out, vec![[0.0; 2]; 480]);
}

#[test]
fn invalid_buffers_and_transforms() {
    assert!(Resampler::new(4000, 192000).is_some());
    assert!(Resampler::new(3999, 48000).is_none());
    assert!(Resampler::new(48000, 192001).is_none());
    assert!(Resampler::new(0, 48000).is_none());
    assert!(Resampler::new(48000, 0).is_none());
    assert!(Track::new(44100, 48000, 3, 2).is_none());
    let track = Track::new(44100, 48000, 2, 2).unwrap();
    assert!(!track.add(&[1.0], 0, 0, 0.0, 1.0, &mut [0.0; 2]));
    assert!(!track.add(&[], 0, 0, 0.0, 1.0, &mut [0.0]));
    let size = Size { width: 1, height: 1 };
    assert_eq!(Size { width: 4096, height: 4096 }.bytes(), Some(25_165_824));
    assert_eq!(Size { width: 4097, height: 1 }.bytes(), None);
    let transform = Transform { matrix: [0.0, 1.0, -1.0, 0.0], translation: [1.0, 0.0] };
    assert_eq!(transform.shown(Turn::None), Some(Turn::Quarter));
    assert!(place(&[0, 1], size, size, transform).is_none());
    for matrix in [[0.0; 4], [1.0, 0.5, 0.0, 1.0], [f64::NAN, 0.0, 0.0, 1.0]] {
        assert!(place(&[0, 1, 2], size, size, Transform { matrix, ..transform }).is_none());
    }
}

#[test]
fn three_pixels_use_the_swift_weights_and_repeat_the_odd_edges() {
    let size = Size { width: 3, height: 1 };
    let bytes = std::array::from_fn::<_, 12, _>(|i| (17 + i * 31) as u8);
    for (matrix, full_range, planes, pixels) in [
        (Matrix::Bt601, false, [52, 159, 45, 146, 146, 112, 112], [71, 0, 0, 255, 107, 9, 1, 255, 193, 7, 100, 255]),
        (Matrix::Bt601, true, [42, 166, 34, 149, 149, 110, 110], [79, 0, 0, 255, 110, 23, 16, 255, 184, 21, 102, 255]),
        (Matrix::Bt709, false, [53, 160, 47, 145, 145, 113, 113], [80, 0, 0, 255, 116, 18, 0, 255, 208, 31, 101, 255]),
        (Matrix::Bt709, true, [44, 168, 36, 147, 147, 111, 111], [86, 0, 0, 255, 117, 31, 15, 255, 197, 41, 103, 255]),
    ] {
        let color = Color { matrix, full_range };
        let mut yuv = [0; 7];
        let mut rgba = [0; 12];
        color.planes(&bytes, size, Order::Rgba, 1, &mut yuv).unwrap();
        color.pixels(&bytes[..7], size, Order::Rgba, 1, &mut rgba).unwrap();
        assert_eq!(yuv, planes);
        assert_eq!(rgba, pixels);
        let mut bgra = bytes;
        for pixel in bgra.as_chunks_mut::<4>().0 {
            pixel.swap(0, 2);
        }
        color.planes(&bgra, size, Order::Bgra, 0, &mut yuv).unwrap();
        color.pixels(&bytes[..7], size, Order::Bgra, 0, &mut rgba).unwrap();
        for pixel in rgba.as_chunks_mut::<4>().0 {
            pixel.swap(0, 2);
        }
        assert_eq!(yuv, planes);
        assert_eq!(rgba, pixels);
    }
}

#[test]
fn invalid_frame_lengths_leave_the_destination_alone() {
    let color = Color { matrix: Matrix::Bt709, full_range: false };
    let size = Size { width: 1, height: 1 };
    for (packed, planar) in [(3, 3), (5, 3), (4, 2), (4, 4)] {
        let mut pixels = [7; 5];
        let mut planes = [8; 4];
        assert!(color.planes(&pixels[..packed], size, Order::Bgra, 1, &mut planes[..planar]).is_none());
        assert!(color.pixels(&planes[..planar], size, Order::Bgra, 1, &mut pixels[..packed]).is_none());
        assert_eq!(pixels, [7; 5]);
        assert_eq!(planes, [8; 4]);
    }
}
