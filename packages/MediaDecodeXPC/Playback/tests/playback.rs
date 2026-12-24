use media_playback::answer;
use flate2::read::GzDecoder;
use std::io::Read;

const BLOCK: usize = 256 << 10;

fn request(command: u64, id: u64, fields: &[&[u8]]) -> Vec<u8> {
    [&command.to_le_bytes()[..], &id.to_le_bytes()].into_iter().chain(fields.iter().copied()).flatten().copied().collect()
}

fn word(bytes: &[u8], index: usize) -> u64 {
    u64::from_le_bytes(bytes[index * 8..index * 8 + 8].try_into().unwrap())
}

fn ask(data: &[u8], id: u64, body: Vec<u8>) -> Option<Vec<u8>> {
    serve(id, body, |offset, length| &data[offset..offset + length])
}

fn serve<B: AsRef<[u8]>>(id: u64, body: Vec<u8>, mut read: impl FnMut(usize, usize) -> B) -> Option<Vec<u8>> {
    let mut reply = answer(&body)?;
    for _ in 0..40 {
        if word(&reply, 0) == 0 {
            return Some(reply[8..].to_vec());
        }
        let (offset, length) = (word(&reply, 1) as usize, word(&reply, 2) as usize);
        answer(&request(2, id, &[&(offset as u64).to_le_bytes(), read(offset, length).as_ref()]))?;
        reply = if u64::from_le_bytes(body[..8].try_into().unwrap()) == 1 { answer(&request(3, id, &[]))? } else { answer(&body)? };
    }
    None
}

fn look(id: u64) -> u64 {
    word(&answer(&request(3, id, &[])).unwrap(), 5)
}

fn open(data: &[u8], id: u64, edge: u32) -> Option<[u64; 4]> {
    let info = ask(data, id, request(1, id, &[&(data.len() as u64).to_le_bytes(), &edge.to_le_bytes(), &30u32.to_le_bytes()]))?;
    Some([word(&info, 0), word(&info, 1), word(&info, 2), word(&info, 3)])
}

type Frames = (bool, Vec<u64>, Vec<u8>);

fn frames(data: &[u8], id: u64, from: u64, count: u32) -> Option<Frames> {
    let reply = ask(data, id, request(4, id, &[&from.to_le_bytes(), &count.to_le_bytes()]))?;
    let found = word(&reply, 1) as usize;
    Some((word(&reply, 0) == 1, (0..found).map(|index| word(&reply, 2 + index)).collect(), reply[16 + found * 8..].to_vec()))
}

fn tone(data: &[u8], id: u64, from: u64) -> (u64, usize, f64) {
    let (mut at, mut samples, mut start) = (from, Vec::new(), None);
    let (mut rate, mut channels);
    loop {
        let reply = ask(data, id, request(5, id, &[&at.to_le_bytes(), &9600u32.to_le_bytes()])).unwrap();
        start.get_or_insert(word(&reply, 0));
        (rate, channels) = (word(&reply, 2), word(&reply, 3) as usize);
        let pcm: Vec<i16> = reply[32..].chunks_exact(2).map(|pair| i16::from_le_bytes([pair[0], pair[1]])).collect();
        at = word(&reply, 0) + (pcm.len() / channels) as u64 * 1_000_000 / rate;
        samples.extend(pcm.chunks_exact(channels).map(|frame| frame[0]));
        if word(&reply, 1) == 1 {
            break;
        }
    }
    let body = &samples[samples.len() / 4..samples.len() * 3 / 4];
    let crossings = body.windows(2).filter(|pair| pair[0] < 0 && pair[1] >= 0).count();
    (start.unwrap(), samples.len(), crossings as f64 * rate as f64 / body.len() as f64)
}

#[test]
fn plays_a_video_in_order_and_loops() {
    let data = include_bytes!("media/tone.mp4");
    assert_eq!(open(data, 1, 160), Some([160, 90, 4_000_000, 1]));
    let (mut starts, mut from) = (Vec::<u64>::new(), 0);
    loop {
        let (ended, found, pixels) = frames(data, 1, from, 8).unwrap();
        assert_eq!(pixels.len(), found.len() * 160 * 90 * 3 / 2);
        starts.extend(&found);
        if ended {
            break;
        }
        from = starts.last().unwrap() + 1;
    }
    assert_eq!(starts.len(), 120);
    assert!(starts.windows(2).all(|pair| (33_000..34_000).contains(&(pair[1] - pair[0]))));
    let first = frames(data, 1, 0, 1).unwrap();
    assert_eq!(first.1, [0]);
    let middle = frames(data, 1, 2_510_000, 2).unwrap();
    assert_eq!(middle.1, [2_500_000, 2_533_333]);
    assert_ne!(first.2, middle.2[..first.2.len()]);
    assert_eq!(look(1), 1);
}

fn with_headers(video: &[u8], headers: &[&[u8]]) -> Vec<u8> {
    let at = places(video, b"avcC")[0] + 10;
    let old = usize::from(u16::from_be_bytes([video[at], video[at + 1]])) + 2;
    let units: Vec<u8> = headers.iter().flat_map(|header| [&(header.len() as u16).to_be_bytes()[..], header].concat()).collect();
    let mut edited = [&video[..at], &units, &video[at + old..]].concat();
    edited[at - 1] = 0xe0 | headers.len() as u8;
    for parent in [b"moov", b"trak", b"mdia", b"minf", b"stbl", b"stsd", b"avc1", b"avcC"] {
        let head = places(&video[..at], parent).pop().unwrap() - 4;
        let size = u32::from_be_bytes(video[head..head + 4].try_into().unwrap()) as usize + units.len() - old;
        edited[head..head + 4].copy_from_slice(&(size as u32).to_be_bytes());
    }
    edited
}

#[test]
fn a_video_says_which_colours_it_uses() {
    let plain = include_bytes!("media/tone.mp4");
    let start = [0x67, 0x64, 0, 0x0d, 0xac, 0xd9, 0x41, 0x41, 0x9f, 0x9f, 0x01];
    let end = [0x80, 0, 0, 3, 0, 0x80, 0, 0, 0x1e, 0x07, 0x8a, 0x14, 0xcb];
    let picture = {
        open(plain, 3200, 320).unwrap();
        frames(plain, 3200, 0, 4).unwrap()
    };
    let header = |signal: &[u8]| [&start[..], signal, &end].concat();
    let (limited, full, limited709, full709, full601) = (header(&[0x68]), header(&[0x6c]), header(&[0x6a, 4, 4, 2]), header(&[0x6e, 4, 4, 2]), header(&[0x6e, 4, 4, 0x0c]));
    let unreadable = [0x67];
    let cases: [(&[&[u8]], u64); 10] = [
        (&[&limited], 1),
        (&[&full], 5),
        (&[&limited709], 3),
        (&[&full709], 7),
        (&[&full601], 5),
        (&[&full709, &full709], 7),
        (&[&full709, &limited], 1),
        (&[&limited, &full709], 1),
        (&[&full709, &unreadable], 1),
        (&[&unreadable, &full709], 1),
    ];
    for (id, (headers, expected)) in (3201..).zip(cases) {
        let data = with_headers(plain, headers);
        assert_eq!(open(&data, id, 320), Some([320, 180, 4_000_000, 1]), "{id}");
        assert_eq!(look(id), expected, "{id}");
        assert!(frames(&data, id, 0, 4).unwrap() == picture, "{id}");
        answer(&request(6, id, &[])).unwrap();
    }
    answer(&request(6, 3200, &[])).unwrap();
}

#[test]
fn every_picture_of_a_video_with_b_frames_is_shown_at_its_time() {
    for (id, data) in [(3001, &include_bytes!("media/pyramid.mp4")[..]), (3002, include_bytes!("media/open.mp4"))] {
        assert!(open(data, id, 160).is_some());
        let numbers = |from: u64, count: u32| {
            let (ended, starts, pixels) = frames(data, id, from, count).unwrap();
            let shown: Vec<_> = pixels.chunks_exact(160 * 96 * 3 / 2).map(|frame| frame[..160 * 96].iter().map(|pixel| f64::from(*pixel)).sum::<f64>() / 160.0 / 96.0).collect();
            let numbers: Vec<_> = starts.iter().map(|start| (start + 16_667) * 30 / 1_000_000).collect();
            assert_eq!(numbers.len(), shown.len());
            for (number, light) in numbers.iter().zip(shown) {
                assert!((light - 47.5 - *number as f64 * 3.0).abs() < 1.5, "clip {id}, frame {number}, light {light}");
            }
            (ended, numbers, starts.last().copied())
        };
        for count in [1, 3, 8, 32] {
            let (mut all, mut from) = (Vec::new(), 0);
            loop {
                let (ended, numbers, last) = numbers(from, count);
                all.extend(numbers);
                if ended {
                    break;
                }
                from = last.unwrap() + 1;
            }
            assert_eq!(all, (0..60).collect::<Vec<_>>(), "clip {id}, {count} at a time");
        }
        for place in (0..58).map(|index| index * 23 % 58) {
            assert_eq!(numbers(place * 1_000_000 / 30 + 5_000, 2).1, [place, place + 1], "clip {id}");
        }
    }
}

#[test]
fn a_video_says_which_way_it_was_filmed() {
    let upright = include_bytes!("media/tone.mp4");
    let identity = [0x10000i32, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000].map(i32::to_be_bytes).concat();
    let headers: Vec<usize> = upright.windows(identity.len()).enumerate().filter(|(_, bytes)| *bytes == identity).map(|(at, _)| at).collect();
    assert!(!headers.is_empty());
    for (id, turn, [a, b, c, d]) in [(41, 1, [0, 1, -1, 0]), (42, 2, [-1, 0, 0, -1]), (43, 3, [0, -1, 1, 0]), (44, 0, [1, 0, 0, 1])] {
        let mut data = upright.to_vec();
        for &at in &headers {
            for (place, value) in [(0, a), (1, b), (3, c), (4, d)] {
                data[at + place * 4..at + place * 4 + 4].copy_from_slice(&(value * 0x10000i32).to_be_bytes());
            }
        }
        assert_eq!(open(&data, id, 160).map(|info| info[..2].to_vec()), Some(vec![160, 90]));
        assert_eq!(look(id), 1 | turn << 3);
    }
}

fn with_box(data: &[u8], at: usize, old: usize, new: &[u8], parents: &[&[u8; 4]]) -> Vec<u8> {
    let mut edited = [&data[..at], new, &data[at + old..]].concat();
    for parent in parents {
        let head = places(&data[..at], *parent).pop().unwrap() - 4;
        let size = u32::from_be_bytes(data[head..head + 4].try_into().unwrap()) as usize + new.len() - old;
        edited[head..head + 4].copy_from_slice(&(size as u32).to_be_bytes());
    }
    edited
}

fn box_size(data: &[u8], at: usize) -> usize {
    u32::from_be_bytes(data[at..at + 4].try_into().unwrap()) as usize
}

fn with_edits(data: &[u8], track: usize, edits: &[(u32, i32)]) -> Vec<u8> {
    let at = places(data, b"elst")[track] - 4;
    let entries = edits.iter().flat_map(|(length, start)| [length.to_be_bytes(), start.to_be_bytes(), [0, 1, 0, 0]].concat());
    let body: Vec<u8> = [[0; 4], (edits.len() as u32).to_be_bytes()].concat().into_iter().chain(entries).collect();
    let list = [&(body.len() as u32 + 8).to_be_bytes()[..], b"elst", &body].concat();
    with_box(data, at, box_size(data, at), &list, &[b"moov", b"trak", b"edts"])
}

fn sound_track(video: &[u8]) -> Vec<u8> {
    let at = places(video, b"trak")[1] - 4;
    video[at..at + box_size(video, at)].to_vec()
}

fn with_first_track(data: &[u8], track: &[u8]) -> Vec<u8> {
    let mut track = track.to_vec();
    let id = places(&track, b"tkhd")[0] + 16;
    track[id..id + 4].copy_from_slice(&9u32.to_be_bytes());
    with_box(data, places(data, b"trak")[0] - 4, 0, &track, &[b"moov"])
}

fn without_samples(track: &[u8]) -> Vec<u8> {
    [(b"stts", 16u32), (b"stsc", 16), (b"stsz", 20), (b"stco", 16)].iter().fold(track.to_vec(), |track, (name, size)| {
        let at = places(&track, *name)[0] - 4;
        let empty = [&size.to_be_bytes()[..], *name, &vec![0; *size as usize - 8]].concat();
        let old = box_size(&track, at);
        with_box(&track, at, old, &empty, &[b"trak", b"mdia", b"minf", b"stbl"])
    })
}

fn at_352800(flac: &[u8]) -> Vec<u8> {
    let mut data = flac.to_vec();
    let at = places(&data, b"dfLa")[0] + 4 + 4 + 4 + 10;
    assert_eq!(&data[at..at + 2], &[0x0b, 0xb8]);
    (data[at], data[at + 1]) = (0x56, 0x22);
    data
}

#[test]
fn a_trimmed_video_plays_only_what_its_edit_list_keeps() {
    let whole = include_bytes!("media/tone.mp4");
    let trimmed = with_edits(&with_edits(whole, 0, &[(88_200, 1024 + 23_040)]), 1, &[(88_200, 1024 + 66_150)]);
    assert_eq!(open(whole, 690, 160), Some([160, 90, 4_000_000, 1]));
    assert_eq!(open(&trimmed, 691, 160), Some([160, 90, 2_000_000, 1]));
    let (mut starts, mut from, mut first) = (Vec::<u64>::new(), 0, None);
    loop {
        let (ended, found, pixels) = frames(&trimmed, 691, from, 8).unwrap();
        first.get_or_insert(pixels[..160 * 90 * 3 / 2].to_vec());
        starts.extend(&found);
        if ended {
            break;
        }
        from = starts.last().unwrap() + 1;
    }
    assert_eq!((starts.len(), starts[0], *starts.last().unwrap()), (60, 0, 1_966_666));
    assert!(first.unwrap() == frames(whole, 690, 1_500_000, 1).unwrap().2);
    let kept = decode_all_audio(&trimmed, 691, 0, 9600);
    assert_eq!((kept.0, kept.1, kept.2), (0, 44_100, 2));
    assert!((88_200..88_200 + 1024).contains(&(kept.3.len() / 4)));
    assert!(decode_all_audio(whole, 690, 1_500_000, 9600).3.starts_with(&kept.3));
}

#[test]
fn sound_that_starts_later_than_the_picture_waits() {
    let whole = include_bytes!("media/tone.mp4");
    let late = with_edits(whole, 1, &[(44_100, -1), (132_300, 1024)]);
    assert_eq!(open(whole, 692, 160), Some([160, 90, 4_000_000, 1]));
    assert_eq!(open(&late, 693, 160), Some([160, 90, 4_000_000, 1]));
    let (on_time, delayed) = (decode_all_audio(whole, 692, 0, 9600).3, decode_all_audio(&late, 693, 0, 9600).3);
    assert!(delayed[..176_400].iter().all(|byte| *byte == 0));
    assert!(on_time.starts_with(&delayed[176_400..]));
    assert!(delayed[176_400..].iter().any(|byte| *byte != 0));
}

#[test]
fn planes_keep_the_color_of_a_scaled_video() {
    let data = include_bytes!("media/tone.mp4");
    let mean = |plane: &[u8]| plane.iter().map(|value| f64::from(*value)).sum::<f64>() / plane.len() as f64;
    let mut means = vec![];
    for (id, edge) in [(45, 1280), (46, 97)] {
        let [width, height, ..] = open(data, id, edge).unwrap().map(|side| side as usize);
        let pixels = frames(data, id, 0, 1).unwrap().2;
        let (luma, chroma) = pixels.split_at(width * height);
        let (u, v) = chroma.split_at(width.div_ceil(2) * height.div_ceil(2));
        assert_eq!(u.len(), v.len());
        means.push([mean(luma), mean(u), mean(v)]);
    }
    assert!(means[0].iter().zip(means[1]).all(|(a, b)| (a - b).abs() < 1.5), "{means:?}");
}

#[test]
fn plays_the_sound_of_a_video() {
    let data = include_bytes!("media/tone.mp4");
    open(data, 2, 160).unwrap();
    let (start, count, pitch) = tone(data, 2, 0);
    assert_eq!(start, 0);
    assert!((170_000..185_000).contains(&count), "{count}");
    assert!((pitch - 440.).abs() < 3., "{pitch}");
    let (start, count, _) = tone(data, 2, 3_000_000);
    assert_eq!(start, 3_000_000);
    assert!((40_000..52_000).contains(&count), "{count}");
}

#[test]
fn plays_a_voice_message_and_seeks() {
    let data = include_bytes!("media/voice.ogg");
    let info = open(data, 3, 160).unwrap();
    assert_eq!((info[0], info[3]), (0, 1));
    assert!((2_990_000..3_020_000).contains(&info[2]), "{info:?}");
    let (start, count, pitch) = tone(data, 3, 0);
    assert_eq!(start, 0);
    assert!((143_000..146_000).contains(&count), "{count}");
    assert!((pitch - 440.).abs() < 3., "{pitch}");
    let (start, count, _) = tone(data, 3, 2_000_000);
    assert_eq!(start, 2_000_000);
    assert!((46_000..50_000).contains(&count), "{count}");
}

#[test]
fn a_voice_message_has_no_padding_around_it_or_after_a_seek() {
    let data = include_bytes!("media/voice.ogg");
    let length = open(data, 680, 1).unwrap()[2];
    let samples = |from| -> Vec<i32> {
        let (start, _, channels, pcm) = decode_all_audio(data, 680, from, 9600);
        assert_eq!((start, channels), (from, 1));
        pcm.chunks_exact(2).map(|pair| i16::from_le_bytes([pair[0], pair[1]]).into()).collect()
    };
    let (whole, tail) = (samples(0), samples(1_000_000));
    assert_eq!((length, whole.len(), tail.len()), (3_000_000, 144_000, 96_000));
    let error = tail.iter().zip(&whole[48_000..]).take(960).map(|(sought, played)| (sought - played).abs()).max();
    assert!(error < Some(300), "{error:?}");
}

#[test]
fn plays_music() {
    let data = include_bytes!("media/tone.mp3");
    open(data, 4, 160).unwrap();
    assert!((tone(data, 4, 0).2 - 440.).abs() < 5.);
}

#[test]
fn plays_every_tone_of_a_call() {
    let tones: [(&[u8], u64, u64); 6] = [
        (include_bytes!("../../../../Resources/audio/voip_busy.caf"), 44_100, 1000),
        (include_bytes!("../../../../Resources/audio/voip_ringback.caf"), 44_100, 6000),
        (include_bytes!("../../../../Resources/audio/voip_connecting.mp3"), 11_025, 3536),
        (include_bytes!("../../../../Resources/audio/voip_fail.caf"), 11_025, 2050),
        (include_bytes!("../../../../Resources/audio/voip_end.caf"), 44_100, 1200),
        (include_bytes!("../../../../Resources/audio/opening.m4a"), 44_100, 6867),
    ];
    for (index, (data, rate, milliseconds)) in tones.into_iter().enumerate() {
        let id = 9_100 + index as u64;
        assert_eq!(open(data, id, 1).unwrap()[3], 1, "tone {index} has sound");
        let (mut frames, mut at, mut loudest) = (0, 0u64, 0);
        loop {
            let reply = ask(data, id, request(5, id, &[&at.to_le_bytes(), &24_000u32.to_le_bytes()])).unwrap();
            let (start, ended, channels) = (word(&reply, 0), word(&reply, 1), word(&reply, 3));
            assert_eq!(word(&reply, 2), rate, "tone {index}");
            let samples: Vec<i16> = reply[32..].chunks_exact(2).map(|pair| i16::from_le_bytes([pair[0], pair[1]])).collect();
            loudest = samples.iter().map(|sample| i32::from(*sample).abs()).fold(loudest, i32::max);
            let count = samples.len() as u64 / channels;
            frames += count;
            if ended == 1 || count == 0 {
                break;
            }
            at = start + count * 1_000_000 / rate;
        }
        assert!((frames * 1000 / rate).abs_diff(milliseconds) < 120, "tone {index} lasts {} ms", frames * 1000 / rate);
        assert!(loudest > 1000, "tone {index} is audible");
        answer(&request(6, id, &[])).unwrap();
    }
}

const WAV_FRAMES: u32 = 300 * 48_000;
const WAV_BYTES: u64 = 44 + WAV_FRAMES as u64 * 4;

fn wav(offset: usize, length: usize) -> Vec<u8> {
    assert!(offset + length <= WAV_BYTES as usize && length <= 2 << 20);
    let mut data = Vec::with_capacity(length);
    if offset == 0 {
        data.extend(b"RIFF");
        data.extend((WAV_BYTES as u32 - 8).to_le_bytes());
        data.extend(b"WAVEfmt ");
        data.extend(16u32.to_le_bytes());
        data.extend(1u16.to_le_bytes());
        data.extend(2u16.to_le_bytes());
        data.extend(48_000u32.to_le_bytes());
        data.extend(192_000u32.to_le_bytes());
        data.extend(4u16.to_le_bytes());
        data.extend(16u16.to_le_bytes());
        data.extend(b"data");
        data.extend((WAV_FRAMES * 4).to_le_bytes());
    }
    let first = offset.saturating_sub(44) as u32 / 4;
    let end = (offset + length - 44) as u32 / 4;
    data.extend((first..end).flat_map(u32::to_le_bytes));
    data
}

fn open_wav(id: u64) {
    let start = request(1, id, &[&WAV_BYTES.to_le_bytes(), &160u32.to_le_bytes(), &30u32.to_le_bytes()]);
    let mut bytes = 0;
    let info = serve(id, start, |offset, length| {
        bytes += length;
        assert!(bytes <= 2 * BLOCK);
        wav(offset, length)
    }).expect("open a 300-second WAV");
    assert_eq!((word(&info, 2), word(&info, 3)), (300_000_000, 1));
}

#[test]
fn opens_large_audio_without_downloading_the_body() {
    let id = 80;
    open_wav(id);
    let sound = |at: u64| request(5, id, &[&at.to_le_bytes(), &24_000u32.to_le_bytes()]);
    let missing = answer(&sound(250_000_000)).unwrap();
    assert_eq!(word(&missing, 0), 1);
    assert!(word(&missing, 1) > 40 << 20);
    assert_eq!(answer(&sound(250_000_000)).unwrap(), missing);
    let start = answer(&sound(0)).unwrap();
    assert_eq!((word(&start, 0), word(&start, 1), word(&start, 2)), (0, 0, 0));
    assert!(start[40..].iter().copied().eq((0..24_000u32).flat_map(u32::to_le_bytes)));
    answer(&request(6, id, &[])).unwrap();
}

#[test]
fn streams_large_audio_without_losing_samples() {
    let id = 81;
    open_wav(id);
    let (mut at, mut frame, mut reads) = (0u64, 0u32, 0);
    loop {
        let reply = serve(id, request(5, id, &[&at.to_le_bytes(), &24_000u32.to_le_bytes()]), |offset, length| {
            reads += 1;
            wav(offset, length)
        }).unwrap();
        assert_eq!((word(&reply, 0), word(&reply, 2), word(&reply, 3)), (at, 48_000, 2));
        let pcm = &reply[32..];
        let (samples, tail) = pcm.as_chunks::<4>();
        assert!(tail.is_empty());
        for &sample in samples {
            assert_eq!(u32::from_le_bytes(sample), frame);
            frame += 1;
        }
        if word(&reply, 1) == 1 {
            break;
        }
        assert!(!pcm.is_empty());
        at += pcm.len() as u64 / 4 * 1_000_000 / 48_000;
    }
    assert_eq!(frame, WAV_FRAMES);
    assert!(reads < 40, "{reads} range requests");
    let mut bytes = 0;
    for at in [0u64, 267_133_000, 42_457_000, 300_000_000, 9_210_000, 299_987_000] {
        let reply = serve(id, request(5, id, &[&at.to_le_bytes(), &24_000u32.to_le_bytes()]), |offset, length| {
            bytes += length;
            wav(offset, length)
        }).unwrap();
        if at == 0 {
            assert_eq!(bytes, BLOCK);
        }
        assert_eq!(word(&reply, 0), at);
        let first = (at / 1000) as u32 * 48;
        let last = (first + 24_000).min(WAV_FRAMES);
        assert_eq!(reply.len(), 32 + (last - first) as usize * 4);
        assert_eq!(word(&reply, 1), u64::from(last == WAV_FRAMES));
        assert!(reply[32..].iter().copied().eq((first..last).flat_map(u32::to_le_bytes)));
    }
    assert!(bytes <= 8 * BLOCK);
    answer(&request(6, id, &[])).unwrap();
}

#[test]
fn seeks_in_streaming_mp3_like_a_cached_file() {
    let music = include_bytes!("media/tone.mp3");
    let first_frame = places(music, &[0xff, 0xfb, 0x10, 0xc4])[0];
    let data = music[first_frame..].repeat(250);
    let (stream, cached) = (82, 83);
    open(&data, stream, 160).unwrap();
    open(&data, cached, 160).unwrap();
    answer(&request(2, cached, &[&0u64.to_le_bytes(), &data])).unwrap();
    for at in [93_800_000u64, 20_000_000, 183_200_000, 0] {
        let sound = |id| ask(&data, id, request(5, id, &[&at.to_le_bytes(), &9600u32.to_le_bytes()])).unwrap();
        let expected = sound(cached);
        assert!(expected.len() > 32);
        let actual = sound(stream);
        assert_eq!(actual.len(), expected.len());
        assert!(actual == expected, "different PCM at {at}");
    }
    for id in [stream, cached] {
        answer(&request(6, id, &[])).unwrap();
    }
}

#[test]
fn seeks_to_samples_and_the_real_end_of_large_variable_bitrate_mp3() {
    let music = include_bytes!("media/tone.mp3");
    let first = places(music, &[0xff, 0xfb, 0x10, 0xc4])[0];
    let mut tone = [0; 192];
    tone[..104].copy_from_slice(&music[first..first + 104]);
    tone[2] = 0x54;
    let mut silence = [0; 960];
    silence[..4].copy_from_slice(&[0xff, 0xfb, 0xe4, 0xc4]);
    let mut tag = [0; 192];
    tag[..4].copy_from_slice(&tone[..4]);
    tag[21..29].copy_from_slice(b"Xing\0\0\0\x01");
    tag[29..33].copy_from_slice(&96_000u32.to_be_bytes());

    let id = 87;
    let split = tag.len() + tone.len() * 48_000;
    let size = split + silence.len() * 48_000;
    let read = |offset: usize, length: usize| {
        assert!(length <= 2 << 20 && offset + length <= size);
        (offset..offset + length).map(|i| {
            if i < tag.len() { tag[i] } else if i < split { tone[i % tone.len()] } else { silence[(i - split) % silence.len()] }
        }).collect::<Vec<_>>()
    };
    let mut bytes = 0;
    let start = request(1, id, &[&(size as u64).to_le_bytes(), &160u32.to_le_bytes(), &30u32.to_le_bytes()]);
    let info = serve(id, start, |offset, length| {
        bytes += length;
        read(offset, length)
    }).unwrap();
    assert!(bytes <= 2 * BLOCK);
    assert_eq!(word(&info, 2), 2_304_000_000);

    let sound = |at: u64| request(5, id, &[&at.to_le_bytes(), &11_520u32.to_le_bytes()]);
    let play = |at: u64, limit: usize| {
        let mut total = 0;
        let reply = serve(id, sound(at), |offset, length| {
            total += length;
            assert!(total <= limit, "read {total} bytes seeking to {at}");
            read(offset, length)
        }).unwrap();
        assert_eq!((word(&reply, 0), word(&reply, 2), word(&reply, 3)), (at, 48_000, 1));
        reply
    };
    play(0, 0);
    let reference = play(240_000, 0);
    assert!(reference[32..].iter().any(|v| *v != 0));
    let partial = answer(&request(5, id, &[&15_000_000u64.to_le_bytes(), &96_000u32.to_le_bytes()])).unwrap();
    assert_eq!(word(&partial, 0), 1);
    assert!(play(15_600_000, BLOCK)[32..] == reference[32..]);
    assert!(play(600_000_000, 8 << 20)[32..] == reference[32..]);
    assert_eq!(word(&answer(&sound(2_303_990_000)).unwrap(), 0), 1);
    assert!(play(120_000_000, 0)[32..] == reference[32..]);
    let end = play(2_303_990_000, size);
    assert_eq!((word(&end, 1), end.len()), (1, 32 + 480 * 2));
    assert!(play(120_000_000, 4 << 20)[32..] == reference[32..]);
    let middle = play(1_200_000_000, 16 << 20);
    assert_eq!((word(&middle, 1), middle.len()), (0, reference.len()));
    assert!(middle[32..].iter().all(|v| *v == 0));
    answer(&request(6, id, &[])).unwrap();
}

#[test]
fn seeks_near_the_end_of_an_ogg_without_scanning_the_file() {
    use symphonia::core::{checksum::Crc32, io::Monitor};

    let voice = include_bytes!("media/voice.ogg");
    let pages = places(voice, b"OggS");
    let mut data = voice[..pages[2]].to_vec();
    let mut page = voice[pages[2]..pages[3]].to_vec();
    for second in 1..=3000u32 {
        page[5] = if second == 3000 { 4 } else { 0 };
        page[6..14].copy_from_slice(&(u64::from(second) * 48_000).to_le_bytes());
        page[18..22].copy_from_slice(&(second + 1).to_le_bytes());
        page[22..26].fill(0);
        let mut checksum = Crc32::new(0);
        checksum.process_buf_bytes(&page);
        page[22..26].copy_from_slice(&checksum.crc().to_le_bytes());
        data.extend_from_slice(&page);
    }

    let id = 85;
    open(&data, id, 160).unwrap();
    let at = 2_800_000_000u64;
    let mut bytes = 0;
    let reply = serve(id, request(5, id, &[&at.to_le_bytes(), &9600u32.to_le_bytes()]), |offset, length| {
        bytes += length;
        &data[offset..offset + length]
    }).unwrap();
    assert_eq!((word(&reply, 0), word(&reply, 1)), (at, 0));
    assert!(reply.len() > 32 && bytes < data.len() / 2, "read {bytes} bytes");
    answer(&request(6, id, &[])).unwrap();
}

#[test]
fn reports_a_truncated_audio_page_as_an_error() {
    let voice = include_bytes!("media/voice.ogg");
    let data = &voice[..voice.len() - 1];
    let id = 86;
    open(data, id, 160).unwrap();
    let sound = |at: u64| ask(data, id, request(5, id, &[&at.to_le_bytes(), &96_000u32.to_le_bytes()]));
    assert_eq!(word(&sound(0).unwrap(), 1), 0);
    assert!(sound(2_000_000).is_none());
    answer(&request(6, id, &[])).unwrap();
}

#[test]
fn plays_a_gif() {
    let data = include_bytes!("media/count.gif");
    assert_eq!(open(data, 5, 32), Some([32, 24, 1_000_000, 0]));
    let (ended, starts, _) = frames(data, 5, 0, 6).unwrap();
    assert_eq!((ended, starts.len()), (false, 6));
    let (ended, starts, _) = frames(data, 5, starts[5] + 1, 6).unwrap();
    assert_eq!((ended, starts), (true, vec![600_000, 700_000, 800_000, 900_000]));
}

#[test]
fn a_film_that_was_read_whole_asks_for_no_more_bytes() {
    let films: [&[u8]; 3] = [include_bytes!("media/count.gif"), include_bytes!("media/sticker.webm"), include_bytes!("../../../../Resources/tgs/duck_empty.tgs")];
    for (id, film) in (60..).zip(films) {
        open(film, id, 32).unwrap();
        for from in [0u64, 500_000, 0] {
            let reply = answer(&request(4, id, &[&from.to_le_bytes(), &4u32.to_le_bytes()])).unwrap();
            assert_eq!((word(&reply, 0), word(&reply, 2)), (0, 4));
        }
        answer(&request(6, id, &[])).unwrap();
    }
}

#[test]
fn a_gif_without_a_usable_delay_plays_at_ten_frames_a_second() {
    let source = include_bytes!("media/count.gif");
    let delays = places(source, &[0x21, 0xf9, 4]);
    assert_eq!(delays.len(), 10);
    for (id, hundredths, spacing) in [(50, 0u16, 100_000), (51, 1, 100_000), (52, 2, 20_000), (53, 5, 50_000)] {
        let mut data = source.to_vec();
        for at in &delays {
            data[at + 4..at + 6].copy_from_slice(&hundredths.to_le_bytes());
        }
        assert_eq!(open(&data, id, 32).unwrap()[2], 10 * spacing, "a delay of {hundredths}");
        assert_eq!(frames(&data, id, 0, 32).unwrap().1, (0..10).map(|index| index * spacing).collect::<Vec<_>>());
        answer(&request(6, id, &[])).unwrap();
    }
}

#[test]
fn plays_a_sticker_at_its_size() {
    let data = include_bytes!("../../../../Resources/tgs/duck_empty.tgs");
    let info = open(data, 6, 80).unwrap();
    assert_eq!((info[0], info[1], info[3]), (80, 80, 0));
    let (_, starts, pixels) = frames(data, 6, 0, 4).unwrap();
    assert_eq!(starts, [0, 33_333, 66_667, 100_000]);
    assert!(pixels.chunks_exact(4).any(|pixel| pixel[3] == 255) && pixels.chunks_exact(4).any(|pixel| pixel[3] == 0));
    assert_eq!(frames(data, 6, starts[3] + 1, 1).unwrap().1, [133_333]);
}

#[test]
fn plays_a_video_sticker_with_its_alpha() {
    let data = include_bytes!("media/sticker.webm");
    assert_eq!(open(data, 7, 128), Some([101, 75, 1_000_000, 0]));
    let (ended, starts, pixels) = frames(data, 7, 0, 32).unwrap();
    assert_eq!((ended, starts.len(), &starts[..3]), (true, 30, &[0, 33_000, 67_000][..]));
    let mut straight = Vec::new();
    GzDecoder::new(&include_bytes!("media/sticker.rgba.gz")[..]).read_to_end(&mut straight).unwrap();
    let middle = &pixels[15 * straight.len()..][..straight.len()];
    let mut error = 0;
    for (pixel, source) in middle.chunks_exact(4).zip(straight.chunks_exact(4)) {
        assert_eq!(pixel[3], source[3]);
        error += (0..3).map(|channel| (u32::from(pixel[channel]) * 255).abs_diff(u32::from(source[channel]) * u32::from(source[3]))).sum::<u32>();
    }
    assert!(error / 255 < 101 * 75 * 3 / 2, "{error}");
    assert!(middle.chunks_exact(4).any(|pixel| pixel == [0; 4]) && middle.chunks_exact(4).any(|pixel| pixel[3] == 128));
    assert_eq!(frames(data, 7, 0, 32).unwrap().2, pixels);
    assert_eq!(frames(data, 7, 480_000, 1).unwrap(), (false, vec![500_000], middle.to_vec()));
}

#[test]
fn plays_a_video_emoji_that_changes_size() {
    let data = include_bytes!("media/emoji.webm");
    assert_eq!(open(data, 8, 50), Some([50, 50, 999_000, 0]));
    let (ended, starts, pixels) = frames(data, 8, 0, 32).unwrap();
    assert_eq!((ended, starts.len(), pixels.len()), (true, 30, 30 * 50 * 50 * 4));
    assert!(starts.windows(2).all(|pair| pair[1] - pair[0] > 30_000));
    assert!(pixels.chunks_exact(4).all(|pixel| pixel[3] == 255));
}

fn element(id: &[u8], body: &[u8]) -> Vec<u8> {
    [id, &(body.len() as u64 | 1 << 56).to_be_bytes(), body].concat()
}

fn webm(width: u16, blocks: &[(u16, u8, &[u8])]) -> Vec<u8> {
    let video = [element(&[0xb0], &width.to_be_bytes()), element(&[0xba], &[64])].concat();
    let track = [element(&[0xd7], &[1]), element(&[0x86], b"V_VP9"), element(&[0xe0], &video)].concat();
    let mut out = [element(&[0x1a, 0x45, 0xdf, 0xa3], &[]), element(&[0x16, 0x54, 0xae, 0x6b], &element(&[0xae], &track))].concat();
    for (time, flags, packet) in blocks {
        out.extend(element(&[0x1f, 0x43, 0xb6, 0x75], &[element(&[0xe7], &time.to_be_bytes()), element(&[0xa3], &[&[0x81, 0, 0, *flags], *packet].concat())].concat()));
    }
    out
}

fn places(data: &[u8], code: &[u8]) -> Vec<usize> {
    data.windows(code.len()).enumerate().filter(|(_, part)| *part == code).map(|(at, _)| at).collect()
}

fn opens(data: &[u8]) -> bool {
    let info = open(data, 91, 64);
    answer(&request(6, 91, &[]));
    info.is_some()
}

#[test]
fn plays_a_flagged_sticker_without_alpha_as_opaque() {
    let mut data = include_bytes!("media/sticker.webm").to_vec();
    let additions = places(&data, &[0x75, 0xa1]);
    assert_eq!(additions.len(), 30);
    data[additions[7]] = 0x74;
    assert!(open(&data, 9, 64).is_none());
    answer(&request(6, 9, &[])).unwrap();
    additions.iter().for_each(|at| data[*at] = 0x74);
    assert_eq!(open(&data, 9, 64), Some([64, 47, 1_000_000, 0]));
    let (ended, starts, pixels) = frames(&data, 9, 0, 32).unwrap();
    assert_eq!((ended, starts.len()), (true, 30));
    assert!(pixels.chunks_exact(4).all(|pixel| pixel[3] == 255));
}

fn first_picture() -> &'static [u8] {
    let data = include_bytes!("media/sticker.webm");
    &data[places(data, &[0x49, 0x83, 0x42])[0] - 1..places(data, &[0x75, 0xa1])[0]]
}

#[test]
fn decodes_one_frame_of_a_packet_without_an_index() {
    let packed = webm(101, &[(0, 0, &[first_picture(), &[0x86, 0, 0, 2]].concat())]);
    assert!(open(&packed, 97, 101).is_some());
    assert_eq!(frames(&packed, 97, 0, 4).unwrap().1, [0]);
}

#[test]
fn fails_at_a_damaged_frame_and_without_a_picture() {
    let picture = first_picture();
    let damaged = webm(101, &[(0, 0, picture), (33, 0, &[0x86, 0, 0, 2])]);
    assert_eq!(open(&damaged, 93, 101), Some([101, 64, 66_000, 0]));
    assert_eq!(frames(&damaged, 93, 0, 1).unwrap().1, [0]);
    assert!(frames(&damaged, 93, 1, 1).is_none() && frames(&damaged, 93, 1, 1).is_none());
    let repeated = webm(101, &[(0, 0, picture), (33, 0, &[&[0x88, 0x82, 0x49, 0x83, 0x42, 0x0f, 0xff, 0xff, 0xff, 0xf0], picture].concat())]);
    assert!(open(&repeated, 96, 101).is_some());
    let (ended, starts, pixels) = frames(&repeated, 96, 0, 4).unwrap();
    assert_eq!((ended, starts), (true, vec![0, 33_000]));
    assert_eq!(pixels[..pixels.len() / 2], pixels[pixels.len() / 2..]);
    let hidden = webm(101, &[(0, 0, &[&[0x80], &picture[1..]].concat())]);
    assert!(open(&hidden, 94, 101).is_some() && frames(&hidden, 94, 0, 1).is_none());
    let mut instant = webm(101, &[(0, 0, picture)]);
    instant.splice(12..12, element(&[0x15, 0x49, 0xa9, 0x66], &[element(&[0x2a, 0xd7, 0xb1], &[3, 232]), element(&[0x44, 0x89], &1f32.to_be_bytes())].concat()));
    assert_eq!(open(&instant, 95, 101), Some([101, 64, 20_000, 0]));
    assert_eq!(frames(&instant, 95, 0, 4).unwrap().1, [0]);
}

#[test]
fn refuses_hostile_webm() {
    let (repeat, large) = (&[0x88][..], &[0x82, 0x49, 0x83, 0x42, 0, 0x1f, 0xf0, 0x1f, 0xf0][..]);
    assert!(opens(&webm(512, &[(0, 0, repeat); 900])));
    assert!(opens(&webm(64, &[(0, 0, &[0x88, 0xc0, 1, 0xc0, 0xc0, 4, 0xc0])])));
    assert!(!opens(&webm(64, &[(0, 0, &[0x88, 0xc0, 2, 0xc0, 0xc0, 4, 0xc0])])));
    assert!(!opens(&webm(64, &[(0, 0, &[0x88, 0x88, 0xc1, 1, 1, 0xc1, 0xc0, 6, 0xc0])])));
    assert!(!opens(&webm(512, &[(0, 0, repeat); 901])));
    assert!(!opens(&webm(513, &[(0, 0, repeat)])));
    assert!(!opens(&webm(0, &[(0, 0, repeat)])));
    assert!(!opens(&webm(64, &[])));
    assert!(!opens(&webm(64, &[(0, 4, repeat)])));
    assert!(opens(&webm(64, &[(0, 0, repeat), (5_000, 0, repeat)])));
    assert!(!opens(&webm(64, &[(0, 0, repeat), (10_001, 0, repeat)])));
    assert!(!opens(&webm(64, &[(1, 0, repeat), (0, 0, repeat)])));
    assert!(opens(&webm(64, &[(0, 0, large); 128])));
    assert!(!opens(&webm(64, &[(0, 0, large); 129])));
    assert!(!opens(&webm(64, &[(0, 0, &[0x82, 0x49, 0x83, 0x42, 0x0f, 0xff, 0xff, 0xff, 0xf0])])));
    let heavy = vec![0x88; (1 << 20) + 1];
    assert!(!opens(&webm(64, &[(0, 0, &heavy)])));
    assert!(opens(&webm(64, &[(0, 0, &heavy[1..]); 3])));
    assert!(!opens(&webm(64, &[(0, 0, &heavy[1..]); 4])));

    let data = include_bytes!("media/sticker.webm");
    for end in (4..data.len()).step_by(61) {
        if open(&data[..end], 92, 64).is_some() {
            assert!(frames(&data[..end], 92, 0, 32).is_some());
        }
        answer(&request(6, 92, &[]));
    }
    assert!(!opens(&data[..data.len() / 2]) && !opens(&data[..data.len() - 1]));
    let headers = places(data, &[0x49, 0x83, 0x42]);
    assert_eq!(headers.len(), 2);
    for at in headers {
        let mut data = data.to_vec();
        data[at + 3] |= 15;
        assert!(!opens(&data));
    }
}

#[test]
fn refuses_damaged_input() {
    let sources: [&[u8]; 6] = [
        include_bytes!("media/tone.mp4"),
        include_bytes!("media/voice.ogg"),
        include_bytes!("media/count.gif"),
        include_bytes!("media/tone.mp3"),
        include_bytes!("media/sticker.webm"),
        include_bytes!("media/emoji.webm"),
    ];
    for (index, source) in sources.into_iter().enumerate() {
        for seed in 0..40usize {
            let mut data = source[..source.len() - source.len() * (seed % 4) / 5].to_vec();
            for step in 0..12 {
                let at = (seed * 7919 + step * 104_729) % data.len();
                data[at] ^= (seed * 31 + step + 1) as u8;
            }
            let id = 10_000 + index as u64 * 100 + seed as u64;
            if open(&data, id, 64).is_some() {
                let _ = frames(&data, id, 0, 4);
                let _ = frames(&data, id, 1_500_000, 4);
                let _ = ask(&data, id, request(5, id, &[&0u64.to_le_bytes(), &4800u32.to_le_bytes()]));
            }
            answer(&request(6, id, &[]));
        }
    }
    assert!(answer(&[1, 2, 3]).is_none());
    assert!(answer(&request(4, 9999, &[])).is_none());
    assert!(open(&vec![0; BLOCK + 5], 90, 64).is_none());
}

fn alac_m4a(entries: &[[u8; 4]]) -> Vec<u8> {
    fn atom(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
        [&(body.len() as u32 + 8).to_be_bytes()[..], name, body].concat()
    }
    fn words(values: &[u32]) -> Vec<u8> {
        values.iter().flat_map(|value| value.to_be_bytes()).collect()
    }

    let mut file = atom(b"ftyp", b"M4A \0\0\0\0M4A isom");
    let offset = file.len() as u32 + 8;
    let mut packets = Vec::new();
    for packet in 0..96u32 {
        packets.extend([0x20, 0]);
        let mut carry = 2;
        for frame in packet * 4096..(packet + 1) * 4096 {
            for sample in [frame as u16, packet as u16] {
                packets.push(carry | (sample >> 15) as u8);
                packets.push((sample >> 7) as u8);
                carry = (sample << 1) as u8;
            }
        }
        packets.extend([carry | 1, 0xc0]);
    }
    file.extend(atom(b"mdat", &packets));

    let matrix = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000];
    let mut movie = atom(b"mvhd", &words(&[&[0, 0, 0, 1000, 8192, 65536, 1 << 24, 0, 0][..], &matrix, &[0, 0, 0, 0, 0, 0, 3]].concat()));
    for (index, entry) in entries.iter().enumerate() {
        let mut track = atom(b"tkhd", &words(&[&[3, 0, 0, index as u32 + 1, 0, 8192, 0, 0, 0, 1 << 24][..], &matrix, &[0, 0]].concat()));
        let mut media = atom(b"mdhd", &words(&[0, 0, 0, 48000, 96 * 4096, 0x55c40000]));
        media.extend(atom(b"hdlr", b"\0\0\0\0\0\0\0\0soun\0\0\0\0\0\0\0\0\0\0\0\0\0"));
        let mut format = words(&[0, 1, 0, 0, 0x20010, 0, 48000 << 16]);
        if entry == b"alac" {
            format.extend(atom(b"alac", &words(&[0, 4096, 0x0010280a, 0x0e020000, 16388, 0, 48000])));
        }
        let mut table = atom(b"stsd", &[words(&[0, 1]), atom(entry, &format)].concat());
        let (count, frames, size) = if entry == b"sowt" { (4096, 1, 4) } else { (96, 4096, 16388) };
        table.extend(atom(b"stts", &words(&[0, 1, count, frames])));
        table.extend(atom(b"stsc", &words(&[0, 1, 1, count, 1])));
        table.extend(atom(b"stsz", &words(&[0, size, count])));
        table.extend(atom(b"stco", &words(&[0, 1, offset])));
        let mut minf = atom(b"smhd", &[0; 8]);
        minf.extend(atom(b"dinf", &atom(b"dref", &[words(&[0, 1]), atom(b"url ", &words(&[1]))].concat())));
        minf.extend(atom(b"stbl", &table));
        media.extend(atom(b"minf", &minf));
        track.extend(atom(b"mdia", &media));
        movie.extend(atom(b"trak", &track));
    }
    file.extend(atom(b"moov", &movie));
    file
}

#[test]
fn streams_and_seeks_alac_m4a() {
    let data = alac_m4a(&[*b"alac"]);
    assert!(data.len() > 2 * BLOCK);
    let cached = 3060;
    assert_eq!(open(&data, cached, 160), Some([0, 0, 8_192_000, 1]));
    answer(&request(2, cached, &[&0u64.to_le_bytes(), &data])).unwrap();
    let (_, rate, channels, full) = decode_all_audio(&data, cached, 0, 4096);
    assert_eq!((rate, channels, full.len()), (48000, 2, 96 * 4096 * 4));
    assert!(full.iter().any(|byte| *byte != 0));

    let streamed = 3061;
    let mut bytes = 0;
    let start = request(1, streamed, &[&(data.len() as u64).to_le_bytes(), &160u32.to_le_bytes(), &30u32.to_le_bytes()]);
    serve(streamed, start, |offset, length| {
        bytes += length;
        &data[offset..offset + length]
    }).unwrap();
    assert!(bytes < data.len() - BLOCK);
    let opened = bytes;
    for from in [5_000_000u64, 2_000_000] {
        let sound = |id| request(5, id, &[&from.to_le_bytes(), &4800u32.to_le_bytes()]);
        let reply = serve(streamed, sound(streamed), |offset, length| {
            bytes += length;
            &data[offset..offset + length]
        }).unwrap();
        assert!(reply == answer(&sound(cached)).unwrap()[8..]);
        assert_eq!(word(&reply, 0), from);
        let at = from as usize / 1000 * 48 * 4;
        assert!(reply[32..] == full[at..at + 4800 * 4]);
    }
    assert!(bytes > opened);
    answer(&request(6, streamed, &[])).unwrap();
    open(&data, streamed, 160).unwrap();
    assert!(decode_all_audio(&data, streamed, 0, 997).3 == full);
    for id in [cached, streamed] {
        answer(&request(6, id, &[])).unwrap();
    }
}

#[test]
fn selects_only_alac_after_the_mp4_aac_path() {
    let aac = include_bytes!("media/tone.mp4");
    assert_eq!(open(aac, 3062, 160), Some([160, 90, 4_000_000, 1]));
    assert!((tone(aac, 3062, 0).2 - 440.).abs() < 3.);
    answer(&request(6, 3062, &[])).unwrap();

    let mixed = alac_m4a(&[*b"sowt", *b"alac"]);
    open(&mixed, 3063, 160).unwrap();
    let reply = ask(&mixed, 3063, request(5, 3063, &[&0u64.to_le_bytes(), &2u32.to_le_bytes()])).unwrap();
    assert_eq!(&reply[32..], &[0, 0, 0, 0, 1, 0, 0, 0]);
    answer(&request(6, 3063, &[])).unwrap();

    for (id, entry) in [(3064, *b"mp4a"), (3065, *b"sowt")] {
        assert!(open(&alac_m4a(&[entry]), id, 160).is_none());
        answer(&request(6, id, &[]));
    }
    let prefixed = [b"\0\0\0\x08free".as_slice(), aac].concat();
    assert!(open(&prefixed, 3066, 160).is_none());
    answer(&request(6, 3066, &[]));
}

#[test]
fn plays_and_seeks_mp3_opus_and_flac_sound_of_a_video() {
    let files = [(include_bytes!("media/mp3.mp4").as_slice(), 2), (include_bytes!("media/opus.mp4"), 600), (include_bytes!("media/flac.mp4"), 0)];
    for (id, (data, limit)) in (3070..).zip(files) {
        assert_eq!(open(data, id, 160), Some([64, 48, 3_000_000, 1]), "{id}");
        let (start, rate, channels, full) = decode_all_audio(data, id, 0, 4096);
        assert_eq!((start, rate, channels), (0, 48000, 1), "{id}");
        assert_eq!(full.len() / 2, 144_000, "{id}");
        let whole: Vec<i16> = full.chunks_exact(2).map(|pair| i16::from_le_bytes([pair[0], pair[1]])).collect();
        for (at, pitch) in [(12_000, 440.), (84_000, 880.)] {
            let crossings = whole[at..at + 48_000].windows(2).filter(|pair| pair[0] < 0 && pair[1] >= 0).count();
            assert!((crossings as f64 - pitch).abs() < 3., "{id}: {crossings}");
        }
        let change = (60_000..84_000).step_by(480).find(|at| whole[*at..at + 480].windows(2).filter(|pair| pair[0] < 0 && pair[1] >= 0).count() > 6).unwrap();
        assert!(change.abs_diff(72_000) <= 960, "{id}: {change}");
        for from in [2_500_000u64, 700_000] {
            let reply = ask(data, id, request(5, id, &[&from.to_le_bytes(), &4800u32.to_le_bytes()])).unwrap();
            assert_eq!((word(&reply, 0), reply.len()), (from, 32 + 9600), "{id}");
            let at = from as usize * 48 / 1000;
            let loudest = reply[32..].chunks_exact(2).zip(&whole[at..]).map(|(pair, sample)| i16::from_le_bytes([pair[0], pair[1]]).abs_diff(*sample)).max();
            assert!(loudest.unwrap() <= limit, "{id} {from}: {loudest:?}");
        }
        answer(&request(6, id, &[])).unwrap();
    }
}

#[test]
fn sound_ends_where_the_file_says() {
    let files = [include_bytes!("media/mp3.mp4").as_slice(), include_bytes!("media/opus.mp4"), include_bytes!("media/flac.mp4")];
    for (id, data) in (3080..).step_by(3).zip(files) {
        open(data, id, 160).unwrap();
        let near = ask(data, id, request(5, id, &[&2_990_000u64.to_le_bytes(), &4800u32.to_le_bytes()])).unwrap();
        assert_eq!((word(&near, 1), near.len()), (1, 32 + 960), "{id}");
        for from in [3_000_000u64, 3_010_000] {
            let past = ask(data, id, request(5, id, &[&from.to_le_bytes(), &4800u32.to_le_bytes()])).unwrap();
            assert_eq!((word(&past, 1), past.len()), (1, 32), "{id} {from}");
        }
        let full = decode_all_audio(data, id, 0, 4096).3;
        answer(&request(6, id, &[])).unwrap();

        let start = box_size(data, places(data, b"elst")[1] + 16);
        let scale = box_size(data, places(data, b"mvhd")[0] + 16);
        let short = with_edits(data, 1, &[(scale as u32 / 1000 * 1_005, start as i32)]);
        open(&short, id + 1, 160).unwrap();
        for chunk in [4096, 317] {
            assert!(decode_all_audio(&short, id + 1, 0, chunk).3 == full[..48_240 * 2], "{id} {chunk}");
        }
        answer(&request(6, id + 1, &[])).unwrap();

        let mut alone = data.to_vec();
        let picture = places(&alone, b"trak")[0];
        alone[picture..picture + 4].copy_from_slice(b"free");
        assert_eq!(open(&alone, id + 2, 160), Some([0, 0, 3_000_000, 1]), "{id}");
        assert!(decode_all_audio(&alone, id + 2, 0, 4096).3 == full, "{id}");
        answer(&request(6, id + 2, &[])).unwrap();
    }
    let aac = include_bytes!("media/tone.mp4");
    let short = with_edits(aac, 1, &[(44_321, 1024)]);
    open(aac, 3090, 160).unwrap();
    open(&short, 3091, 160).unwrap();
    assert!(decode_all_audio(&short, 3091, 0, 4096).3 == decode_all_audio(aac, 3090, 0, 4096).3[..44_321 * 4]);
    assert_eq!(decode_all_audio(aac, 3090, 0, 4096).3.len() / 4, 176_400);
    answer(&request(6, 3090, &[])).unwrap();
    answer(&request(6, 3091, &[])).unwrap();
}

#[test]
fn a_track_that_cannot_play_does_not_hide_the_next_one() {
    let alac = alac_m4a(&[*b"alac"]);
    let flac = include_bytes!("media/flac.mp4");
    let sounds = [include_bytes!("media/mp3.mp4").as_slice(), include_bytes!("media/opus.mp4"), flac, include_bytes!("media/tone.mp4")].map(sound_track);
    let firsts = sounds.iter().map(|track| without_samples(track)).chain([sound_track(&at_352800(flac))]);
    open(&alac, 3100, 160).unwrap();
    let expected = decode_all_audio(&alac, 3100, 0, 4096);
    answer(&request(6, 3100, &[])).unwrap();
    for (id, first) in (3101..).zip(firsts) {
        let mixed = with_first_track(&alac, &first);
        assert_eq!(open(&mixed, id, 160), Some([0, 0, 8_192_000, 1]), "{id}");
        assert!(decode_all_audio(&mixed, id, 0, 4096) == expected, "{id}");
        answer(&request(6, id, &[])).unwrap();
    }
    assert_eq!(open(&at_352800(flac), 3110, 160), Some([64, 48, 3_000_000, 0]));
    answer(&request(6, 3110, &[])).unwrap();
}

#[test]
fn an_alac_track_with_an_absurd_rate_does_not_open() {
    let mut data = alac_m4a(&[*b"alac"]);
    let cookie = data.windows(4).rposition(|window| window == b"alac").unwrap();
    data[cookie + 28..cookie + 32].copy_from_slice(&u32::MAX.to_be_bytes());
    let times = data.windows(4).rposition(|window| window == b"stts").unwrap();
    data[times + 16..times + 20].copy_from_slice(&0xa900_1000u32.to_be_bytes());
    assert!(open(&data, 3068, 160).is_none());
    answer(&request(6, 3068, &[]));
}

#[test]
fn refuses_an_mp4_whose_box_never_ends() {
    let (tone, alac) = (include_bytes!("media/tone.mp4").to_vec(), alac_m4a(&[*b"alac"]));
    for file in [tone, alac] {
        for name in [b"mvhd", b"trak", b"tkhd", b"mdhd", b"hdlr"] {
            for size in [0, 1, 7] {
                let mut data = file.clone();
                let at = data.windows(4).rposition(|window| window == name).unwrap();
                data[at - 4..at].copy_from_slice(&u32::to_be_bytes(size));
                assert!(open(&data, 3067, 64).is_none(), "{} {size}", name.escape_ascii());
                answer(&request(6, 3067, &[]));
            }
        }
    }
}

fn decode_all_audio(data: &[u8], id: u64, from: u64, chunk_frames: u32) -> (u64, u64, usize, Vec<u8>) {
    let (mut at, mut first_start, mut pcm) = (from, None, Vec::new());
    let (mut rate, mut channels);
    loop {
        let reply = ask(data, id, request(5, id, &[&at.to_le_bytes(), &chunk_frames.to_le_bytes()])).unwrap();
        let start = word(&reply, 0);
        first_start.get_or_insert(start);
        let ended = word(&reply, 1) == 1;
        rate = word(&reply, 2);
        channels = word(&reply, 3) as usize;
        let payload = &reply[32..];
        assert_eq!(payload.len() % (channels * 2), 0);
        pcm.extend_from_slice(payload);
        at = start + (payload.len() / (channels * 2)) as u64 * 1_000_000 / rate;
        if ended {
            break;
        }
    }
    (first_start.unwrap(), rate, channels, pcm)
}

fn surround_wav(frame: [i16; 6]) -> Vec<u8> {
    let sound = frame.map(i16::to_le_bytes).concat().repeat(4800);
    let format = [&1u16.to_le_bytes()[..], &6u16.to_le_bytes(), &48_000u32.to_le_bytes(), &576_000u32.to_le_bytes(), &12u16.to_le_bytes(), &16u16.to_le_bytes()].concat();
    let body = [b"WAVEfmt ", &16u32.to_le_bytes()[..], &format, b"data", &(sound.len() as u32).to_le_bytes(), &sound].concat();
    [b"RIFF", &(body.len() as u32).to_le_bytes()[..], &body].concat()
}

#[test]
fn surround_sound_is_mixed_into_two_channels() {
    let cases = [
        ([10_000, 0, 0, 0, 0, 0], [4142, 0]),
        ([0, 10_000, 0, 0, 0, 0], [0, 4142]),
        ([0, 0, 10_000, 0, 0, 0], [2929, 2929]),
        ([0, 0, 0, 10_000, 0, 0], [0, 0]),
        ([0, 0, 0, 0, 10_000, 0], [2929, 0]),
        ([0, 0, 0, 0, 0, 10_000], [0, 2929]),
        ([i16::MAX; 6], [i16::MAX; 2]),
    ];
    for (id, (frame, expected)) in (60..).zip(cases) {
        let data = surround_wav(frame);
        open(&data, id, 160).unwrap();
        let (_, rate, channels, pcm) = decode_all_audio(&data, id, 0, 960);
        assert_eq!((rate, channels, pcm.len()), (48_000, 2, 4800 * 4));
        assert!(pcm.as_chunks::<4>().0.iter().all(|pair| *pair == expected.map(i16::to_le_bytes).concat()[..]), "{frame:?} became {:?}", &pcm[..4]);
        answer(&request(6, id, &[])).unwrap();
    }
}

#[test]
fn surround_opus_is_mixed_into_two_channels() {
    let data = include_bytes!("media/surround.opus");
    assert_eq!(open(data, 670, 1), Some([0, 0, 800_000, 1]));
    let (_, rate, channels, pcm) = decode_all_audio(data, 670, 0, 9600);
    assert_eq!((rate, channels), (48_000, 2));
    let samples: Vec<f64> = pcm.chunks_exact(2).map(|pair| i16::from_le_bytes([pair[0], pair[1]]).into()).collect();
    let loudness = |side: usize, from: usize| {
        let part = samples[from * 2..][..9600].iter().skip(side).step_by(2);
        (part.map(|sample| sample * sample).sum::<f64>() / 4800.).sqrt()
    };
    for (from, left, right) in [(2400, 4800., 0.), (12_000, 0., 3394.), (21_600, 3394., 3394.), (31_200, 0., 0.)] {
        assert!((loudness(0, from) - left).abs() < 60., "left at {from}: {}", loudness(0, from));
        assert!((loudness(1, from) - right).abs() < 60., "right at {from}: {}", loudness(1, from));
    }
}

#[test]
fn sticker_renderer_reuse_is_exact_across_batches_seeks_and_loops() {
    let cases: &[(&[u8], u64, u32)] = &[
        (include_bytes!("../../../../Resources/tgs/birthday_cake.tgs"), 1001, 128),
        (include_bytes!("../../../../Resources/lottie/dice_roll.tgs"), 1002, 128),
        (include_bytes!("../../../../Resources/tgs/duck_empty.tgs"), 1003, 96),
    ];
    for &(data, id, edge) in cases {
        let info = open(data, id, edge).unwrap();
        let frame_bytes = (info[0] * info[1] * 4) as usize;
        let (mut starts, mut pixels, mut from) = (Vec::<u64>::new(), Vec::new(), 0u64);
        loop {
            let (ended, batch_starts, batch_pixels) = frames(data, id, from, 4).unwrap();
            assert_eq!(batch_pixels.len(), batch_starts.len() * frame_bytes);
            starts.extend(&batch_starts);
            pixels.extend_from_slice(&batch_pixels);
            if ended {
                break;
            }
            from = *starts.last().unwrap() + 1;
        }
        assert!(starts.len() >= 10);
        let mid = starts.len() / 2;
        let (_, seek_starts, seek_pixels) = frames(data, id, starts[mid], 2).unwrap();
        assert_eq!(seek_starts, starts[mid..mid + 2]);
        assert_eq!(seek_pixels, pixels[mid * frame_bytes..(mid + 2) * frame_bytes]);
        let (_, back_starts, back_pixels) = frames(data, id, starts[1], 3).unwrap();
        assert_eq!(back_starts, starts[1..4]);
        assert_eq!(back_pixels, pixels[frame_bytes..4 * frame_bytes]);
        let (mut loop_starts, mut loop_pixels, mut loop_from) = (Vec::<u64>::new(), Vec::new(), 0u64);
        loop {
            let (ended, batch_starts, batch_pixels) = frames(data, id, loop_from, 7).unwrap();
            loop_starts.extend(&batch_starts);
            loop_pixels.extend_from_slice(&batch_pixels);
            if ended {
                break;
            }
            loop_from = *loop_starts.last().unwrap() + 1;
        }
        assert_eq!(loop_starts, starts);
        assert_eq!(loop_pixels, pixels);
        let (ended, empty_starts, empty_pixels) = frames(data, id, u64::MAX / 2, 4).unwrap();
        assert_eq!((ended, empty_starts.is_empty(), empty_pixels.is_empty()), (true, true, true));
        assert_eq!(answer(&request(6, id, &[])), Some(0u64.to_le_bytes().to_vec()));
    }
}

#[test]
fn gif_native_and_downscaled_playback_matches_slices_and_seeks() {
    let data = include_bytes!("media/count.gif");
    for (id, edge, expected_size) in [(1010, 32, (32, 24)), (1011, 20, (20, 15))] {
        let info = open(data, id, edge).unwrap();
        assert_eq!((info[0], info[1], info[3]), (expected_size.0, expected_size.1, 0));
        let frame_bytes = (info[0] * info[1] * 4) as usize;
        let (ended_all, starts_all, pixels_all) = frames(data, id, 0, 32).unwrap();
        assert!(ended_all);
        assert_eq!(starts_all.len(), 10);
        assert_eq!(pixels_all.len(), 10 * frame_bytes);
        let (mut starts_chunked, mut pixels_chunked, mut from) = (Vec::<u64>::new(), Vec::new(), 0u64);
        loop {
            let (ended, batch_starts, batch_pixels) = frames(data, id, from, 3).unwrap();
            starts_chunked.extend(&batch_starts);
            pixels_chunked.extend_from_slice(&batch_pixels);
            if ended {
                break;
            }
            from = *starts_chunked.last().unwrap() + 1;
        }
        assert_eq!(starts_chunked, starts_all);
        assert_eq!(pixels_chunked, pixels_all);
        let (_, seek_starts, seek_pixels) = frames(data, id, starts_all[5], 2).unwrap();
        assert_eq!(seek_starts, starts_all[5..7]);
        assert_eq!(seek_pixels, pixels_all[5 * frame_bytes..7 * frame_bytes]);
        let (ended_past, past_starts, past_pixels) = frames(data, id, 99_999_999, 4).unwrap();
        assert_eq!((ended_past, past_starts.is_empty(), past_pixels.is_empty()), (true, true, true));
        assert_eq!(answer(&request(6, id, &[])), Some(0u64.to_le_bytes().to_vec()));
    }
}

#[test]
fn audio_chunking_cursor_and_seeks_match_across_chunk_sizes() {
    let fixtures: &[(&[u8], u64, u64)] = &[
        (include_bytes!("media/voice.ogg"), 1020, 1_500_000),
        (include_bytes!("media/tone.mp3"), 1021, 500_000),
        (include_bytes!("media/tone.mp4"), 1022, 2_000_000),
    ];
    for &(data, id, seek_us) in fixtures {
        let info = open(data, id, 160).unwrap();
        assert_eq!(info[3], 1);
        let (s_large, r_large, c_large, pcm_large) = decode_all_audio(data, id, 0, 9600);
        let (s_med, r_med, c_med, pcm_med) = decode_all_audio(data, id, 0, 960);
        let (s_small, r_small, c_small, pcm_small) = decode_all_audio(data, id, 0, 317);
        assert_eq!((s_large, r_large, c_large), (s_med, r_med, c_med));
        assert_eq!((s_large, r_large, c_large), (s_small, r_small, c_small));
        assert_eq!(pcm_large, pcm_med);
        assert_eq!(pcm_large, pcm_small);
        assert!(!pcm_large.is_empty());
        let (sk_a, _, _, pcm_sk_a) = decode_all_audio(data, id, seek_us, 4800);
        let (sk_b, _, _, pcm_sk_b) = decode_all_audio(data, id, seek_us, 257);
        assert_eq!(sk_a, sk_b);
        assert_eq!(pcm_sk_a, pcm_sk_b);
        assert!(!pcm_sk_a.is_empty());
        assert_eq!(answer(&request(6, id, &[])), Some(0u64.to_le_bytes().to_vec()));
    }
}

#[test]
fn video_batches_match_through_flush_rewind_and_seek() {
    let video = include_bytes!("media/tone.mp4").as_slice();
    let sticker = include_bytes!("media/sticker.webm").as_slice();
    let emoji = include_bytes!("media/emoji.webm").as_slice();
    for (id, data, edge, total) in [
        (2001, video, 97, 120), (2002, video, 160, 120), (2003, video, 1280, 120),
        (2004, sticker, 128, 30), (2005, sticker, 64, 30), (2006, emoji, 50, 30),
    ] {
        open(data, id, edge).unwrap();
        let play = |count| {
            let (mut starts, mut pixels, mut from) = (Vec::new(), Vec::new(), 0);
            loop {
                let (ended, times, bytes) = frames(data, id, from, count).unwrap();
                starts.extend(times);
                pixels.extend(bytes);
                if ended {
                    break;
                }
                from = starts.last().unwrap() + 1;
            }
            assert_eq!(starts.len(), total);
            (starts, pixels)
        };
        let (times, bytes) = play(8);
        let second = play(15);
        assert_eq!(times, second.0);
        assert!(bytes == second.1);
        let i = total / 2;
        let (_, found, frame) = frames(data, id, times[i], 1).unwrap();
        assert_eq!(found, [times[i]]);
        assert!(frame == bytes[i * frame.len()..(i + 1) * frame.len()]);
        answer(&request(6, id, &[]));
    }
}

#[test]
fn damaged_videos_survive_jumps() {
    let mut seed = 0x9e37_79b9_7f4a_7c15u64;
    let mut below = |limit: usize| {
        seed = (seed ^ seed << 13) ^ (seed ^ seed << 13) >> 7;
        seed ^= seed << 17;
        (seed % limit as u64) as usize
    };
    let clips = [&include_bytes!("media/open.mp4")[..], include_bytes!("media/pyramid.mp4"), include_bytes!("media/weighted.mp4")];
    let (mut shown, mut refused) = (0, 0);
    for round in 0..std::env::var("ROUNDS").map_or(240, |rounds| rounds.parse().unwrap()) {
        let clip = clips[round % clips.len()];
        let mut data = clip.to_vec();
        let at = data.windows(4).position(|name| name == b"mdat").unwrap() + 4;
        let end = data.windows(4).rposition(|name| name == b"moov").filter(|end| *end > at).unwrap_or(data.len()) - 4;
        for _ in 0..1 + below(12) {
            let place = at + below(end - at);
            data[place] = below(256) as u8;
        }
        if open(&data, 900, 160).is_none() {
            assert!(answer(&request(6, 900, &[])).is_some());
            continue;
        }
        for _ in 0..12 {
            match frames(&data, 900, below(2_200_000) as u64, 1 + below(4) as u32) {
                Some((_, starts, _)) => shown += starts.len(),
                None => refused += 1,
            }
        }
        assert!(answer(&request(6, 900, &[])).is_some());
    }
    println!("{shown} pictures, {refused} refused jumps");
    assert!(shown > 1_000);
}
