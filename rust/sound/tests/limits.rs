use telegram_sound::{
    Decoder, Encoder, FRAME, Gather, LARGEST_PACKET, LARGEST_SOUND, Message, Pages, Rate, Reader, again, checksum,
    packets, stored_samples, trim, voice_packets,
};

struct Quiet(usize);

impl Encoder for Quiet {
    fn encode(&mut self, _: &[i16; FRAME], packet: &mut [u8; LARGEST_PACKET]) -> Option<usize> {
        packet[..3].fill(1);
        Some(self.0)
    }
}

impl Decoder for Quiet {
    fn decode(&mut self, _: &[u8], sound: &mut [i16; LARGEST_SOUND]) -> Option<usize> {
        sound[..FRAME].fill(1);
        Some(self.0)
    }
}

struct Failing(usize);

impl Encoder for Failing {
    fn encode(&mut self, _: &[i16; FRAME], _: &mut [u8; LARGEST_PACKET]) -> Option<usize> {
        self.0 = self.0.checked_sub(1)?;
        Some(3)
    }
}

struct Once(usize, usize);

impl Decoder for Once {
    fn decode(&mut self, _: &[u8], sound: &mut [i16; LARGEST_SOUND]) -> Option<usize> {
        self.0 += 1;
        sound[..FRAME].fill(1);
        (self.0 != self.1).then_some(FRAME)
    }
}

fn seal(page: &mut [u8], position: i64) {
    page[6..14].copy_from_slice(&position.to_le_bytes());
    page[22..26].fill(0);
    let sum = checksum(0, page);
    page[22..26].copy_from_slice(&sum.to_le_bytes());
}

fn pages(lookahead: u16, frames: usize, positions: [i64; 3]) -> Vec<u8> {
    let mut file = Vec::new();
    let mut message = Message::new(7, lookahead, "", &mut file);
    message.write(&vec![1; frames * FRAME], &mut Quiet(3), &mut file);
    let last = file.len();
    message.flush(&mut file);
    let (head, others) = file.split_at_mut(47);
    let (tags, sound) = others.split_at_mut(last - 47);
    [head, tags, sound].into_iter().zip(positions).for_each(|(page, position)| seal(page, position));
    file
}

fn file(position: i64) -> Vec<u8> {
    pages(312, 2, [0, 0, position])
}

#[test]
fn a_position_at_the_edge_does_not_overflow() {
    for (position, samples) in
        [(i64::MIN, 0), (i64::MIN + 311, 0), (-2, 0), (312, 0), (313, 1), (i64::MAX, i64::MAX - 312)]
    {
        assert_eq!(stored_samples(&file(position)), samples);
        assert!(Reader::open(file(position)).is_some());
    }
}

#[test]
fn a_file_that_promises_more_sound_than_it_holds_ends() {
    let (file, mut sound) = (file(i64::MAX), [0; LARGEST_SOUND]);
    let mut reader = Reader::open(&file[..]).unwrap();
    assert_eq!(reader.next(&mut Quiet(FRAME), &mut sound).unwrap().len(), FRAME - 312);
    assert_eq!(reader.next(&mut Quiet(FRAME), &mut sound).unwrap().len(), FRAME);
    assert_eq!(reader.next(&mut Quiet(FRAME), &mut sound), None);
    assert!(!reader.is_at_end());
}

#[test]
fn a_codec_that_reports_more_than_the_buffer_holds_fails() {
    let (file, mut sound, mut output) = (file(1920), [0; LARGEST_SOUND], Vec::new());
    let mut reader = Reader::open(&file[..]).unwrap();
    assert_eq!(reader.next(&mut Quiet(LARGEST_SOUND + 1), &mut sound), None);
    let mut message = Message::new(7, 312, "", &mut output);
    assert!(!message.write(&[0; FRAME], &mut Quiet(LARGEST_PACKET + 1), &mut output));
    let message = Message::new(7, 312, "", &mut output);
    assert!(!trim(&file, 0.0, f64::MAX, message, &mut Quiet(FRAME), &mut Quiet(3), &mut output));
}

#[test]
fn every_cut_of_a_file_is_refused_or_read() {
    let file = file(1920);
    for size in 0..file.len() {
        stored_samples(&file[..size]);
        if let Some(mut reader) = Reader::open(&file[..size]) {
            while reader.next(&mut Quiet(FRAME), &mut [0; LARGEST_SOUND]).is_some() {}
        }
    }
}

#[test]
fn a_rate_refuses_a_small_buffer_and_keeps_its_state() {
    for rate in [16_000, 24_000, 44_100, 1, i64::from(i32::MAX)] {
        let (mut small, mut large) = (Rate::new(rate).unwrap(), Rate::new(rate).unwrap());
        let sound: Vec<u8> = (0..40).collect();
        let room = large.room(&sound);
        let (mut first, mut second) = (vec![0; room], vec![0; room]);
        assert!(room == 0 || small.convert(&sound, &mut first[1..]).is_none());
        assert_eq!(small.convert(&sound, &mut first), Some(room));
        assert_eq!(large.convert(&sound, &mut second), Some(room));
        assert_eq!(first, second);
    }
    assert!(Rate::new(0).is_none() && Rate::new(-1).is_none() && Rate::new(1 << 31).is_none());
}

#[test]
fn the_block_of_tags_has_the_length_of_swift() {
    for (version, size) in [(0, 764), (13, 764), (236, 764), (237, 1019), (491, 1019), (492, 1274)] {
        let mut file = Vec::new();
        Message::new(7, 312, &"x".repeat(version), &mut file);
        let laces = &file[47 + 27..][..usize::from(file[47 + 26])];
        assert_eq!(laces.iter().map(|size| usize::from(*size)).sum::<usize>(), size);
    }
}

#[test]
fn an_empty_file_begins_a_new_message() {
    let (mut fresh, mut continued) = (Vec::new(), Vec::new());
    let mut first = Message::new(7, 312, "", &mut fresh);
    let begun = Message::new(7, 312, "", &mut continued);
    let mut second = again(&[], begun, &mut Quiet(FRAME), &mut Quiet(3), &mut continued).unwrap();
    for (message, output) in [(&mut first, &mut fresh), (&mut second, &mut continued)] {
        assert!(message.write(&[1; 3000], &mut Quiet(3), output) && message.finish(&mut Quiet(3), output));
    }
    assert_eq!(fresh, continued);
    assert!(again(&[0], first, &mut Quiet(FRAME), &mut Quiet(3), &mut fresh).is_none());
}

#[test]
fn an_equal_rate_never_gives_back_its_last_sample() {
    let (mut rate, mut output) = (Rate::new(48_000).unwrap(), [0; 4]);
    assert_eq!(rate.convert(&[1, 0, 2, 0, 3, 0], &mut output), Some(2));
    assert_eq!(output, [1, 2, 0, 0]);
    assert_eq!(rate.finish(), ([0; 3], 0));
}

#[test]
fn an_encoder_that_fails_ends_the_message_as_in_swift() {
    for (packets, answers, size) in
        [(0, [false; 3], 841), (1, [true, false, false], 841), (2, [true; 3], 876), (3, [true; 3], 876)]
    {
        let (mut encoder, mut output) = (Failing(packets), Vec::new());
        let mut message = Message::new(7, 312, "", &mut output);
        let written = message.write(&[1; 1500], &mut encoder, &mut output);
        let finished = [(); 2].map(|_| message.finish(&mut encoder, &mut output));
        assert_eq!(([written, finished[0], finished[1]], output.len()), (answers, size));
    }
}

#[test]
fn pages_without_a_position_leave_the_length_alone() {
    for (positions, samples) in [([-1, -1, -1], 0), ([0, 0, -1], 0), ([5, -1, -1], 5), ([-1, 5, -1], 5), ([7, 6, 5], 5)]
    {
        let (file, mut sound, mut heard) = (pages(0, 1, positions), [0; LARGEST_SOUND], 0);
        let mut reader = Reader::open(&file[..]).unwrap();
        while let Some(sound) = reader.next(&mut Quiet(FRAME), &mut sound) {
            heard += sound.len();
        }
        assert_eq!((heard, reader.is_at_end(), stored_samples(&file)), (samples, true, samples as i64));
    }
}

#[test]
fn a_file_that_ends_with_its_head_has_no_length() {
    let head = pages(0, 1, [5000, 0, 0]);
    for (size, samples) in [(46, 0), (47, 0), (48, 5000), (49, 5000)] {
        assert_eq!(stored_samples(&head[..size]), samples);
    }
}

#[test]
fn a_page_is_full_with_255_laces() {
    let mut pages = Pages::new(1);
    assert_eq!(pages.position(), 0);
    for laces in 1..=256 {
        pages.add(&[1], 0, false);
        assert_eq!(pages.is_full(), laces >= 255);
    }
}

#[test]
fn a_reader_gives_what_is_left_and_stops_at_a_failure_as_in_swift() {
    for (position, fails, heard, decoded, end) in [
        (0, 1, &[][..], 0, true),
        (1, 0, &[1], 1, true),
        (1, 1, &[], 1, false),
        (960, 2, &[960], 1, true),
        (961, 0, &[960, 1], 2, true),
        (961, 2, &[960], 2, false),
        (2880, 0, &[960, 960, 960], 3, true),
        (2880, 1, &[], 1, false),
        (2881, 0, &[960, 960, 960], 3, false),
    ] {
        let (file, mut decoder, mut sound) = (pages(0, 3, [0, 0, position]), Once(0, fails), [0; LARGEST_SOUND]);
        let mut reader = Reader::open(&file[..]).unwrap();
        let answers = [(); 4].map(|_| reader.next(&mut decoder, &mut sound).map(<[i16]>::len));
        assert_eq!(answers.iter().flatten().copied().collect::<Vec<_>>(), heard);
        assert_eq!(answers[heard.len()..], [None; 4][heard.len()..]);
        assert_eq!((decoder.0, reader.is_at_end()), (decoded, end));
    }
}

#[test]
fn a_cut_needs_a_whole_range_and_an_encoder_that_lasts_as_in_swift() {
    let file = pages(0, 3, [0, 0, 2880]);
    for (start, end, frames, samples) in [
        (-0.01, 0.02, 9, None),
        (-1e-9, 0.06, 9, None),
        (0.02, 0.02, 9, None),
        (0.0, 0.0601, 9, None),
        (0.0, 0.06, 0, None),
        (0.0, 0.06, 2, None),
        (0.0, 0.06, 3, Some(2880)),
        (0.01, 0.05, 1, None),
        (0.01, 0.05, 2, Some(1920)),
    ] {
        let mut output = Vec::new();
        let message = Message::new(7, 0, "", &mut output);
        let done = trim(&file, start, end, message, &mut Quiet(FRAME), &mut Failing(frames), &mut output);
        assert_eq!(done.then(|| stored_samples(&output)), samples, "{start} {end} {frames}");
    }
}

#[test]
fn the_last_sample_comes_at_the_end_and_only_once() {
    let sound: Vec<u8> = [1000i16, -2000, 32767, -32768, 7].iter().flat_map(|sample| sample.to_le_bytes()).collect();
    for (input, expected, count) in [
        (16_000, &[1000, 0, -1000, -2000, 9589, 21178, 32767, 10922, -10923, -32768, -21843, -10918][..], 3),
        (24_000, &[1000, -500, -2000, 15383, 32767, 0, -32768, -16380], 2),
    ] {
        let mut rate = Rate::new(input).unwrap();
        let mut output = vec![0; rate.room(&sound)];
        assert_eq!(rate.convert(&sound, &mut output), Some(expected.len()));
        assert_eq!((&output[..], rate.finish(), rate.finish()), (expected, ([7; 3], count), ([0; 3], 0)));
    }
}

#[test]
fn a_cleared_gather_begins_anew() {
    let mut gather = Gather::<u8, 4>::default();
    assert_eq!(gather.next(&[1, 2]), (2, None));
    gather.clear();
    assert!(gather.held().is_empty());
    assert_eq!(gather.next(&[3, 4, 5, 6, 7]), (4, Some(&[3, 4, 5, 6])));
}

#[test]
fn the_buffers_have_the_sizes_of_the_opus_codec() {
    assert_eq!((FRAME, LARGEST_PACKET, LARGEST_SOUND), (960, 3832, 5760));
}

#[test]
fn a_low_rate_makes_only_so_much_sound_at_once() {
    let sound = |samples: usize| vec![0; samples * 2];
    let mut slow = Rate::new(1).unwrap();
    assert_eq!(slow.room(&sound(22)), 21 * 48_000);
    for samples in [23, 50, 100_000] {
        assert_eq!(slow.room(&sound(samples)), 0);
        assert_eq!(slow.convert(&sound(samples), &mut vec![0; 1 << 21]), None);
    }
    assert_eq!(slow.convert(&sound(22), &mut vec![0; 1 << 20]), Some(21 * 48_000));
    for (rate, times) in [(8000, 6), (12_000, 4), (48_000, 1)] {
        assert_eq!(Rate::new(rate).unwrap().room(&sound(2_000_001)), 2_000_000 * times);
    }
}

#[test]
fn every_sample_of_a_rate_follows_the_formula() {
    let ends = [i16::MIN, i16::MAX, i16::MIN + 1, -1, 0, 1];
    let sound: Vec<i16> = (0..6000)
        .map(|index| if index % 36 < 9 { ends[index * index % 7 % 6] } else { (index * 40_503) as i16 })
        .collect();
    let bytes: Vec<u8> = sound.iter().flat_map(|sample| sample.to_le_bytes()).collect();
    for rate in [
        1000, 8000, 11_025, 12_000, 22_050, 32_000, 44_100, 44_101, 44_160, 48_000, 64_000, 88_200, 96_000, 192_000,
        240_000,
    ] {
        let expected: Vec<i16> = (0..)
            .map(|index| ((index * rate / 48_000) as usize, index * rate % 48_000))
            .take_while(|(place, _)| place + 1 < sound.len())
            .map(|(place, phase)| {
                let sum = i64::from(sound[place]) * (48_000 - phase) + i64::from(sound[place + 1]) * phase;
                ((sum.abs() + 24_000) / 48_000 * sum.signum()) as i16
            })
            .collect();
        for piece in [2, 6, 66, 882, 12_000] {
            let (mut converter, mut output) = (Rate::new(rate).unwrap(), Vec::new());
            for bytes in bytes.chunks(piece) {
                let start = output.len();
                output.resize(start + converter.room(bytes), 0);
                assert!(converter.convert(bytes, &mut output[start..]).is_some());
            }
            assert!(output == expected, "{rate} {piece}");
        }
    }
}

#[test]
fn waveform_uses_the_same_uneven_buckets_at_both_display_sizes() {
    use telegram_sound::waveform;

    let peaks: Vec<_> = (1..=997).collect();
    for count in [1, 100, 400, 997] {
        let expected: Vec<_> = (1..=count).map(|i| (i * peaks.len() / count) as i16).collect();
        assert_eq!(waveform(&peaks, count).unwrap().samples, expected);
    }
    assert_eq!(waveform(&peaks, usize::MAX).unwrap().samples, peaks);
    assert_eq!(waveform(&peaks, 0), None);
    assert_eq!(waveform(&[], 400), None);
}

#[test]
fn packets_are_split_between_pages_and_empty_or_round_ones_are_kept() {
    let mut pages = Pages::new(9);
    let expected: Vec<Vec<u8>> = [0, 1, 254, 255, 256, 510, 70_000, 3]
        .into_iter()
        .map(|size| vec![(size % 251) as u8; size])
        .collect();
    for (index, packet) in expected.iter().enumerate() {
        pages.add(packet, index as i64, index == 7);
    }
    let (mut flags, mut positions, mut data) = (Vec::new(), Vec::new(), Vec::new());
    while !pages.is_empty() {
        let mut page = Vec::new();
        pages.next(&mut page);
        flags.push(page[5]);
        positions.push(pages.position());
        data.extend_from_slice(&page);
    }
    assert_eq!(flags, [2, 5]);
    assert_eq!(positions, [5, 7]);
    let (read, end) = packets(&data).unwrap();
    assert_eq!(read, expected);
    assert_eq!(end, 7);
}

#[test]
fn a_length_below_zero_is_an_empty_recording() {
    let mut head_file = Vec::new();
    let _ = Message::new(1, 312, "libopus 1.6.1", &mut head_file);
    let (headers, _) = packets(&head_file).unwrap();
    for end in [i64::MIN, -2, 100] {
        let (mut pages, mut data) = (Pages::new(1), Vec::new());
        for packet in &headers {
            pages.add(packet, 0, false);
        }
        pages.add(&vec![0; 1920], end, true);
        while !pages.is_empty() {
            pages.next(&mut data);
        }
        let (skipped, left, audio) = voice_packets(&data).unwrap();
        assert_eq!((skipped, left, audio.len()), (312, 0, 1));
    }
}

#[test]
fn stepped_message_matches_direct_message_byte_for_byte() {
    for (lookahead, fail_at, counts) in [
        (312u16, 0usize, &[0usize, 1, 647, 960, 961, 5000][..]),
        (0, 0, &[480, 480, 1920, 1]),
        (960, 0, &[100, 2000, 3000]),
        (312, 1, &[1500]),
        (312, 2, &[1500]),
        (312, 3, &[3000, 1000]),
    ] {
        let (mut direct_out, mut stepped_out) = (Vec::new(), Vec::new());
        let mut direct = Message::new(7, lookahead, "libopus 1.6.1", &mut direct_out);
        let mut stepped = Message::new(7, lookahead, "libopus 1.6.1", &mut stepped_out);
        assert_eq!(direct_out, stepped_out);
        let mut direct_enc = Failing(if fail_at == 0 { usize::MAX } else { fail_at });
        let mut stepped_enc = Failing(if fail_at == 0 { usize::MAX } else { fail_at });
        for &count in counts {
            let pcm: Vec<i16> = (0..count).map(|i| (i as i16).wrapping_mul(17)).collect();
            let pcm_bytes: Vec<u8> = pcm.iter().flat_map(|s| s.to_le_bytes()).collect();
            let d_ok = direct.write(&pcm, &mut direct_enc, &mut direct_out);
            let mut frames = Vec::new();
            let mut s_ok = stepped.take_frames(&pcm_bytes, &mut frames);
            if s_ok {
                for chunk in frames.chunks_exact(FRAME * 2) {
                    let mut frame = [0i16; FRAME];
                    for (dst, pair) in frame.iter_mut().zip(chunk.chunks_exact(2)) {
                        *dst = i16::from_ne_bytes([pair[0], pair[1]]);
                    }
                    let mut pkt = [0u8; LARGEST_PACKET];
                    let encoded = stepped_enc.encode(&frame, &mut pkt);
                    let pushed = stepped.push_packet(encoded.map(|n| &pkt[..n]), &mut stepped_out);
                    if !pushed {
                        s_ok = false;
                        break;
                    }
                }
            }
            assert_eq!((d_ok, direct.duration(), &direct_out), (s_ok, stepped.duration(), &stepped_out));
            direct.flush(&mut direct_out);
            stepped.flush(&mut stepped_out);
            assert_eq!(direct_out, stepped_out);
        }
        let d_fin = direct.finish(&mut direct_enc, &mut direct_out);
        let mut finish_frames = Vec::new();
        let s_fin = match stepped.take_finish_frames(&mut finish_frames) {
            None => false,
            Some(true) => true,
            Some(false) => {
                let mut ok = true;
                for chunk in finish_frames.chunks_exact(FRAME * 2) {
                    let mut frame = [0i16; FRAME];
                    for (dst, pair) in frame.iter_mut().zip(chunk.chunks_exact(2)) {
                        *dst = i16::from_ne_bytes([pair[0], pair[1]]);
                    }
                    let mut pkt = [0u8; LARGEST_PACKET];
                    let encoded = stepped_enc.encode(&frame, &mut pkt);
                    if !stepped.push_packet(encoded.map(|n| &pkt[..n]), &mut stepped_out) {
                        ok = false;
                        break;
                    }
                }
                ok && stepped.complete_finish(&mut stepped_out)
            }
        };
        assert_eq!((d_fin, direct.is_finished(), &direct_out), (s_fin, stepped.is_finished(), &stepped_out));
        if d_fin {
            let (skipped, left, list) = voice_packets(&stepped_out).unwrap();
            let reader = Reader::open(&stepped_out[..]).unwrap();
            assert_eq!(skipped, usize::from(lookahead));
            assert_eq!(left == 0, reader.is_at_end());
            assert!(!list.is_empty() || left == 0);
        }
    }
}
