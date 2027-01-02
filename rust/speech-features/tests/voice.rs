#![forbid(unsafe_code)]

use telegram_speech_features::{VoicePcm48, VoicePrepared};

#[test]
fn swift_frames_and_final_samples() {
    for line in include_str!("voice.txt").lines() {
        let mut fields = line.split_whitespace();
        let mut seed = fields.next().unwrap().parse::<u64>().unwrap();
        let mut numbers = fields.map(|s| s.parse::<usize>().unwrap());
        let channels = numbers.next().unwrap();
        let mode = numbers.next().unwrap();
        let frames = numbers.next().unwrap();
        let lengths: Vec<_> = numbers.by_ref().take(frames).collect();
        let mut sampler = VoicePcm48::default();
        let mut prepared = VoicePrepared::from_rate(48000).unwrap();
        let mut actual = Vec::new();
        let mut output = Vec::new();
        for length in lengths {
            let pcm: Vec<_> = (0..length * channels * 2)
                .map(|i| {
                    seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
                    match mode {
                        1 => [0, 128, 255, 127][i % 4],
                        2 => {
                            if i == 1 {
                                128
                            } else {
                                0
                            }
                        }
                        _ => (seed >> 32) as u8,
                    }
                })
                .collect();
            assert!(sampler.append(&pcm, channels, &mut output));
            assert_eq!(output.len(), numbers.next().unwrap());
            assert!(prepared.append(&pcm, channels, &mut actual));
            assert_eq!(actual.len(), output.len());
        }
        sampler.finish(&mut output);
        assert!(prepared.finish(&mut actual));
        assert!(actual.iter().map(|x| x.to_bits()).eq(output.iter().map(|x| x.to_bits())));
        assert!(output.iter().map(|x| x.to_bits() as usize).eq(numbers));
    }
}

#[test]
fn every_split_keeps_the_same_samples() {
    let pcm: Vec<_> = (0..386).map(|i| (i * 37) as u8).collect();
    let mut sampler = VoicePcm48::default();
    let mut expected = Vec::new();
    assert!(sampler.append(&pcm, 1, &mut expected));
    sampler.finish(&mut expected);
    for split in (2..pcm.len()).step_by(2) {
        let mut sampler = VoicePcm48::default();
        let mut actual = Vec::new();
        assert!(sampler.append(&pcm[..split], 1, &mut actual));
        assert!(sampler.append(&pcm[split..], 1, &mut actual));
        sampler.finish(&mut actual);
        assert_eq!(actual, expected);
    }
}

#[test]
fn invalid_frames_leave_the_stream_and_output_alone() {
    let mut sampler = VoicePcm48::default();
    let mut output = vec![42.0];
    assert!(sampler.append(&[0; 96], 1, &mut output));
    let bytes = vec![1; (1 << 20) + 2];
    for (length, channels) in [(0, 1), (3, 1), (2, 2), (4, 0), (6, 3), (4, usize::MAX), (bytes.len(), 1)] {
        assert!(!sampler.append(&bytes[..length], channels, &mut output));
    }
    assert_eq!(output, [42.0]);
    assert!(sampler.append(&[0; 2], 1, &mut output));
    assert_eq!(output, [42.0, 0.0]);
    sampler.finish(&mut output);
    sampler.finish(&mut output);
    assert!(!sampler.append(&[0; 2], 1, &mut output));
    assert_eq!(output.len(), 18);
    assert!(output[1..].iter().all(|&x| x == 0.0));
}

#[test]
fn empty_stream_and_maximum_frame() {
    let mut output = Vec::new();
    VoicePcm48::default().finish(&mut output);
    assert!(output.is_empty());
    let mut sampler = VoicePcm48::default();
    assert!(sampler.append(&vec![0; 1 << 20], 1, &mut output));
    sampler.finish(&mut output);
    assert_eq!(output.len(), 524288usize.div_ceil(3));
    assert!(output.iter().all(|&v| v == 0.0));
}
