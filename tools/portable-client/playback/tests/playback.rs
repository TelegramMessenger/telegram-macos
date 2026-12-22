use client_playback::answer;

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
fn refuses_damaged_input() {
    for (index, source) in [&include_bytes!("media/tone.mp4")[..], include_bytes!("media/voice.ogg"), include_bytes!("media/count.gif"), include_bytes!("media/tone.mp3")].into_iter().enumerate() {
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
