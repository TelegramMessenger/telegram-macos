use client_playback::answer;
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
    let mut reply = answer(&body)?;
    for _ in 0..40 {
        if word(&reply, 0) == 0 {
            return Some(reply[8..].to_vec());
        }
        let (offset, length) = (word(&reply, 1) as usize, word(&reply, 2) as usize);
        answer(&request(2, id, &[&(offset as u64).to_le_bytes(), &data[offset..offset + length]]))?;
        reply = if u64::from_le_bytes(body[..8].try_into().unwrap()) == 1 { answer(&request(3, id, &[]))? } else { answer(&body)? };
    }
    None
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
        assert_eq!(pixels.len(), found.len() * 160 * 90 * 4);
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
    assert!(first.2.chunks_exact(4).all(|pixel| pixel[3] == 255));
}

#[test]
fn displays_mp4_track_rotations_and_reflections() {
    let source = include_bytes!("media/tone.mp4");
    let track = source.windows(4).position(|bytes| bytes == b"tkhd").unwrap() + 4;
    let matrix_at = track + if source[track] == 1 { 52 } else { 40 };
    let one = 1 << 16;
    let projection = 1 << 30;
    for (edge, coded_height) in [(160, 90), (80, 45)] {
        open(source, 701, edge).unwrap();
        let (_, _, raw) = frames(source, 701, 0, 1).unwrap();
        let normal = image::RgbaImage::from_raw(edge, coded_height, raw).unwrap();
        answer(&request(6, 701, &[])).unwrap();
        for (matrix, expected) in [
            ([0, one, 0, -one, 0, 0, 180 * one, 0, projection], image::imageops::rotate90(&normal)),
            ([-one, 0, 0, 0, -one, 0, 320 * one, 180 * one, projection], image::imageops::rotate180(&normal)),
            ([0, -one, 0, one, 0, 0, 0, 320 * one, projection], image::imageops::rotate270(&normal)),
            ([-one, 0, 0, 0, one, 0, 320 * one, 0, projection], image::imageops::flip_horizontal(&normal)),
            ([one, 0, 0, 0, -one, 0, 0, 180 * one, projection], image::imageops::flip_vertical(&normal)),
            ([0, one, 0, one, 0, 0, 0, 0, projection], image::imageops::flip_horizontal(&image::imageops::rotate90(&normal))),
            ([0, -one, 0, -one, 0, 0, 180 * one, 320 * one, projection], image::imageops::flip_horizontal(&image::imageops::rotate270(&normal))),
            ([one / 2, 0, 0, 0, one, 0, 0, 0, projection], normal.clone()),
        ] {
            let mut rotated = source.to_vec();
            for (index, value) in matrix.into_iter().enumerate() {
                let at = matrix_at + index * 4;
                rotated[at..at + 4].copy_from_slice(&i32::to_be_bytes(value));
            }
            let (width, height) = expected.dimensions();
            assert_eq!(open(&rotated, 702, edge), Some([u64::from(width), u64::from(height), 4_000_000, 1]));
            let (_, starts, pixels) = frames(&rotated, 702, 0, 1).unwrap();
            assert_eq!(starts, [0]);
            assert!(pixels == expected.into_raw(), "rotation must be applied to pixels, not only dimensions");
            answer(&request(6, 702, &[])).unwrap();
        }
    }
}

#[test]
fn plays_mp4_with_leading_padding() {
    let source = include_bytes!("media/tone.mp4");
    let file_type_end = u32::from_be_bytes(source[..4].try_into().unwrap()) as usize;
    let padding_end = file_type_end + u32::from_be_bytes(source[file_type_end..file_type_end + 4].try_into().unwrap()) as usize;
    assert_eq!(&source[file_type_end + 4..file_type_end + 8], b"free");
    for kind in [b"free", b"wide", b"skip"] {
        let mut bytes = [&source[file_type_end..padding_end], &source[..file_type_end], &source[padding_end..]].concat();
        bytes[4..8].copy_from_slice(kind);
        assert_eq!(open(&bytes, 721, 160), Some([160, 90, 4_000_000, 1]));
        let (_, starts, pixels) = frames(&bytes, 721, 0, 1).unwrap();
        assert_eq!(starts, [0]);
        assert_eq!(pixels.len(), 160 * 90 * 4);
        answer(&request(6, 721, &[])).unwrap();
    }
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
    assert_eq!(info[2], 3_000_000);
    let (start, count, pitch) = tone(data, 3, 0);
    assert_eq!(start, 0);
    assert_eq!(count, 144_000, "the Ogg granule defines exactly 3 seconds at 48 kHz");
    assert!((pitch - 440.).abs() < 3., "{pitch}");
    let (start, count, _) = tone(data, 3, 2_000_000);
    assert_eq!(start, 2_000_000);
    assert_eq!(count, 48_000);
}

fn ogg_page_size(page: &[u8]) -> usize {
    let segments = usize::from(page[26]);
    27 + segments + page[27..27 + segments].iter().map(|&size| usize::from(size)).sum::<usize>()
}

fn set_ogg_granule(page: &mut [u8], granule: u64) {
    page[6..14].copy_from_slice(&granule.to_le_bytes());
    page[22..26].fill(0);
    let mut checksum = 0u32;
    for &byte in page.iter() {
        checksum ^= u32::from(byte) << 24;
        for _ in 0..8 {
            checksum = if checksum & 0x8000_0000 != 0 { (checksum << 1) ^ 0x04c1_1db7 } else { checksum << 1 };
        }
    }
    page[22..26].copy_from_slice(&checksum.to_le_bytes());
}

#[test]
fn plays_opus_with_a_nonzero_first_granule_and_seeks() {
    let id = 711;
    let mut data = include_bytes!("media/voice.ogg").to_vec();
    let mut at = 0;
    while at < data.len() {
        let size = ogg_page_size(&data[at..]);
        let page = &mut data[at..at + size];
        let granule = u64::from_le_bytes(page[6..14].try_into().unwrap());
        if granule > 0 && granule != u64::MAX {
            set_ogg_granule(page, granule + 5 * 48_000);
        }
        at += size;
    }
    assert_eq!(open(&data, id, 160), Some([0, 0, 3_000_000, 1]));
    let (start, count, _) = tone(&data, id, 0);
    assert_eq!((start, count), (0, 144_000));
    let (start, count, _) = tone(&data, id, 2_000_000);
    assert_eq!((start, count), (2_000_000, 48_000));
    answer(&request(6, id, &[])).unwrap();
}

#[test]
fn plays_opus_when_the_audio_is_on_one_page() {
    let id = 712;
    let data = include_bytes!("media/voice.ogg");
    let comment_at = ogg_page_size(data);
    let audio_at = comment_at + ogg_page_size(&data[comment_at..]);
    let first = &data[audio_at..];
    let lacing = &first[27..27 + usize::from(first[26])];
    let segments = lacing.iter().enumerate().filter(|(_, size)| **size < 255).nth(5).unwrap().0 + 1;
    let first_packet_at = 27 + lacing.len();
    let payload = lacing[..segments].iter().map(|&size| usize::from(size)).sum::<usize>();
    let mut short = data[..audio_at].to_vec();
    short.extend_from_slice(&first[..27 + segments]);
    short.extend_from_slice(&first[first_packet_at..first_packet_at + payload]);
    let page = &mut short[audio_at..];
    page[5] = 4;
    page[26] = segments as u8;
    let pre_skip_at = 27 + usize::from(data[26]) + 10;
    let pre_skip = u64::from(u16::from_le_bytes(data[pre_skip_at..pre_skip_at + 2].try_into().unwrap()));
    set_ogg_granule(page, pre_skip + 4_800);
    assert_eq!(open(&short, id, 160), Some([0, 0, 100_000, 1]));
    let (start, count, _) = tone(&short, id, 0);
    assert_eq!((start, count), (0, 4_800));
    answer(&request(6, id, &[])).unwrap();
}

#[test]
fn plays_music() {
    let data = include_bytes!("media/tone.mp3");
    open(data, 4, 160).unwrap();
    assert!((tone(data, 4, 0).2 - 440.).abs() < 5.);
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
    assert!(!opens(&data));
    additions.iter().for_each(|at| data[*at] = 0x74);
    assert_eq!(open(&data, 9, 64), Some([64, 47, 1_000_000, 0]));
    let (ended, starts, pixels) = frames(&data, 9, 0, 32).unwrap();
    assert_eq!((ended, starts.len()), (true, 30));
    assert!(pixels.chunks_exact(4).all(|pixel| pixel[3] == 255));
}

#[test]
fn fails_at_a_damaged_frame_and_without_a_picture() {
    let data = include_bytes!("media/sticker.webm");
    let picture = &data[places(data, &[0x49, 0x83, 0x42])[0] - 1..places(data, &[0x75, 0xa1])[0]];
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
            let id = 100 + index as u64 * 100 + seed as u64;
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
