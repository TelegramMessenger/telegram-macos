use video_captions::{AudioWindow, Pcm, PcmBlock};

struct Mixer {
    pcm: Pcm,
    scratch: Vec<f32>,
}

impl Mixer {
    fn new(window: Option<&AudioWindow>) -> Self {
        Self {
            pcm: Pcm::new(window),
            scratch: Vec::new(),
        }
    }

    fn mix(&mut self, block: PcmBlock<'_>, start: f64, samples: &mut [f32]) -> bool {
        let Some((first, count)) =
            self.pcm
                .mix_slice(block, start, samples.len(), &mut self.scratch)
        else {
            return false;
        };
        samples[first..first + count].copy_from_slice(&self.scratch[..count]);
        true
    }
}

fn mono(data: &[u8], sample_rate: u32, pts: f64) -> PcmBlock<'_> {
    PcmBlock {
        data,
        channels: 1,
        sample_count: data.len() / 2,
        sample_rate,
        pts,
    }
}

#[test]
fn hls_and_local_frames_use_the_same_sample_grid() {
    let request = AudioWindow::new(0.0..4.0, None).unwrap();
    for (segment_start, rate, pts, count, first_sample) in [
        (2.005333, 48000, 97280.0 / 48000.0, 480, 32427),
        (2.000007, 96000, 2.0 + 1031.0 / 96000.0, 1024, 32172),
    ] {
        let part = request.segment(segment_start, 3.0).unwrap();
        let frame = [0, 64].repeat(count);
        let mix = |window: &AudioWindow| {
            let mut samples = vec![0.0; window.sample_range().len()];
            assert!(Mixer::new(Some(window)).mix(
                mono(&frame, rate, pts),
                window.origin(),
                &mut samples
            ));
            samples
        };
        let local = mix(&request);
        assert_eq!(
            local.iter().position(|&sample| sample == 0.5),
            Some(first_sample)
        );
        assert_eq!(local[part.sample_range()], mix(&part));
    }
}

#[test]
fn windows_clip_padding_and_use_one_origin_for_both_ends() {
    let request = AudioWindow::new(10.0..16.0, None).unwrap();
    assert_eq!(request.sample_range(), 0..96000);
    let part = request.segment(12.00002, 13.00004).unwrap();
    assert_eq!(part.sample_range(), 16000..64001);
    assert_eq!(
        request.segment(9.0, 17.0).unwrap().sample_range(),
        request.sample_range()
    );
    assert_eq!(request.segment(16.0, 18.0), None);
    assert_eq!(request.segment(1.0, 10.0), None);
    assert_eq!(AudioWindow::new(0.0..0.0, None), None);
    assert_eq!(AudioWindow::new(0.0..92.0, None), None);
    assert_eq!(AudioWindow::new(0.0..f64::INFINITY, None), None);
}

#[test]
fn a_frame_boundary_preserves_the_last_sample_at_44100_hz() {
    let mut mixer = Mixer::new(None);
    let mut first = [0; 2048];
    first[2047] = 64;
    let mut samples = [0.0; 744];
    assert!(mixer.mix(mono(&first, 44100, 0.0), 0.0, &mut samples));
    assert!(mixer.mix(mono(&[0; 2048], 44100, 1024.0 / 44100.0), 0.0, &mut samples));
    assert_eq!(samples[371], 0.25);
}

#[test]
fn eight_khz_repeats_both_samples_equally() {
    let mut samples = [0.0; 4];
    assert!(Mixer::new(None).mix(mono(&[0, 64, 0, 192], 8000, 0.0), 0.0, &mut samples));
    assert_eq!(samples, [0.5, 0.5, -0.5, -0.5]);
}

#[test]
fn splitting_frames_does_not_change_the_mix() {
    let data: Vec<_> = (0..8192_usize).map(|index| (index * 37) as u8).collect();
    for rate in [
        8000, 11025, 12000, 16000, 22050, 44100, 48000, 96000, 192_000,
    ] {
        let mix = |lengths: &[usize]| {
            let mut mixer = Mixer::new(None);
            let mut samples = [0.0; 4096];
            let mut offset = 0;
            for length in lengths {
                let block = PcmBlock {
                    data: &data[offset * 4..(offset + length) * 4],
                    channels: 2,
                    sample_count: *length,
                    sample_rate: rate,
                    pts: 10.0 + (offset as f64 - 3.0) / f64::from(rate),
                };
                mixer.mix(block, 10.0, &mut samples);
                offset += length;
            }
            samples
        };
        let whole = mix(&[2048]);
        let split = mix(&[1, 2, 1, 3, 73, 944, 1024]);
        assert!(whole.iter().any(|&sample| sample != 0.0));
        assert_eq!(
            (0..whole.len()).find(|&index| whole[index] != split[index]),
            None,
            "first mismatch at {rate} Hz"
        );
    }
}

#[test]
fn a_gap_or_a_format_change_discards_the_partial_average() {
    for (sample_rate, channels, pts, target) in [
        (48000, 1, 3.0 / 48000.0, 1),
        (48000, 2, 1.0 / 48000.0, 0),
        (44100, 1, 1.0 / 48000.0, 0),
    ] {
        let mut mixer = Mixer::new(None);
        let mut samples = [0.0; 2];
        assert!(!mixer.mix(mono(&[0, 64], 48000, 0.0), 0.0, &mut samples));
        let block = PcmBlock {
            data: &[0, 128].repeat(3 * channels),
            channels,
            sample_count: 3,
            sample_rate,
            pts,
        };
        assert!(mixer.mix(block, 0.0, &mut samples));
        assert_eq!(samples[target], -1.0);
        assert_eq!(samples[1 - target], 0.0);
    }
}

#[test]
fn stereo_at_48_khz_starts_at_its_timestamp() {
    let data = [[0, 64, 0, 0].repeat(3), [0, 128, 0, 128].repeat(3)].concat();
    let block = PcmBlock {
        data: &data,
        channels: 2,
        sample_count: 6,
        sample_rate: 48000,
        pts: 30.0 + 2.0 / 16000.0,
    };
    assert_eq!(
        Pcm::new(None).mix_slice(block, 30.0, 5, &mut Vec::new()),
        Some((2, 2))
    );
    let mut samples = [0.0; 5];
    assert!(Mixer::new(None).mix(block, 30.0, &mut samples));
    assert_eq!(samples, [0.0, 0.0, 0.25, -1.0, 0.0]);
}

#[test]
fn sound_before_the_start_is_clipped_and_invalid_sound_is_refused() {
    let mut mixer = Mixer::new(None);
    let mut samples = [0.0; 2];
    let data = [0, 0, 0, 64, 0, 192, 0, 0];
    let block = mono(&data, 16000, 1.0 - 1.0 / 16000.0);
    assert!(mixer.mix(block, 1.0, &mut samples));
    assert_eq!(samples, [0.5, -0.5]);
    let block = mono(&data, 16000, 1.0);
    let two_channels = PcmBlock {
        channels: 2,
        ..block
    };
    assert!(!mixer.mix(two_channels, 1.0, &mut samples));
    let no_time = PcmBlock {
        pts: f64::NAN,
        ..block
    };
    assert!(!mixer.mix(no_time, 1.0, &mut samples));
}
