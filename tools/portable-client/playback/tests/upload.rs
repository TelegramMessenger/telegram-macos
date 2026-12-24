use client_playback::answer;

fn request(command: u64, id: u64, fields: &[&[u8]]) -> Vec<u8> {
    [&command.to_le_bytes()[..], &id.to_le_bytes()].into_iter().chain(fields.iter().copied()).flatten().copied().collect()
}

fn word(bytes: &[u8], index: usize) -> u64 {
    u64::from_le_bytes(bytes[index * 8..index * 8 + 8].try_into().unwrap())
}

fn upload(data: &[u8], id: u64) -> Option<Vec<u8>> {
    let body = request(7, id, &[&(data.len() as u64).to_le_bytes()]);
    let result = (0..20).find_map(|_| {
        let reply = answer(&body);
        let Some(reply) = reply else { return Some(None) };
        if word(&reply, 0) == 0 {
            return Some(Some(reply[8..].to_vec()));
        }
        let (offset, length) = (word(&reply, 1) as usize, word(&reply, 2) as usize);
        assert!((1..=2 << 20).contains(&length));
        answer(&request(2, id, &[&(offset as u64).to_le_bytes(), &data[offset..offset + length]])).unwrap();
        None
    });
    answer(&request(6, id, &[])).unwrap();
    result.unwrap()
}

#[test]
fn prepares_an_mp4_without_claiming_tail_metadata_can_stream() {
    let clip = upload(include_bytes!("media/tone.mp4"), 71).unwrap();
    assert_eq!([0, 1, 2, 3, 4, 5].map(|index| word(&clip, index)), [320, 180, 4_000_000, 0, 320, 180]);
    assert!(clip[48..].starts_with(&[0xff, 0xd8]));
    assert!(clip.ends_with(&[0xff, 0xd9]));
}

const TONE: &[u8] = include_bytes!("media/tone.mp4");

fn at(bytes: &[u8], name: &[u8]) -> usize {
    bytes.windows(name.len()).position(|part| part == name).unwrap()
}

#[test]
fn checks_track_transforms_edits_and_sample_bounds() {
    let mut rotated = TONE.to_vec();
    let start = at(TONE, b"tkhd") + 44;
    let rotation = [0i32, 65536, 0, -65536, 0].map(i32::to_be_bytes).concat();
    rotated[start..start + rotation.len()].copy_from_slice(&rotation);
    let clip = upload(&rotated, 72).unwrap();
    assert_eq!([0, 1, 4, 5].map(|index| word(&clip, index)), [180, 320, 180, 320]);
    assert_eq!(image::load_from_memory(&clip[48..]).unwrap().to_rgb8().dimensions(), (180, 320));
    for (name, offset, value) in [
        (b"tkhd", 44, 1),
        (b"elst", 16, 90000),
        (b"stco", 12, 8),
        (b"stco", 12, u32::MAX),
        (b"ftyp", 4, 0),
        (b"avcC", 4, 0),
    ] {
        let mut invalid = TONE.to_vec();
        let pos = at(TONE, name) + offset;
        invalid[pos..pos + 4].copy_from_slice(&value.to_be_bytes());
        assert!(upload(&invalid, 73).is_none(), "{name:?}");
    }
    assert!(upload(&TONE[..TONE.len() - 1], 74).is_none());
    assert!(upload(include_bytes!("media/tone.mp3"), 75).is_none());
}

#[test]
fn fast_start_requires_the_complete_metadata_before_the_samples() {
    let begin = at(TONE, b"mdat") - 4;
    let end = at(TONE, b"moov") - 4;
    let mut metadata = TONE[end..].to_vec();
    let adjustment = metadata.len() as u32;
    for i in 0..metadata.len() - 4 {
        if &metadata[i..i + 4] == b"stco" {
            let read = |bytes: &[u8]| u32::from_be_bytes(bytes[..4].try_into().unwrap());
            let count = read(&metadata[i + 8..]) as usize;
            for entry in metadata[i + 12..].chunks_exact_mut(4).take(count) {
                entry.copy_from_slice(&(read(entry) + adjustment).to_be_bytes());
            }
        }
    }
    let data = [&TONE[..begin], &metadata, &TONE[begin..end]].concat();
    let clip = upload(&data, 76).unwrap();
    assert_eq!(word(&clip, 3), 1);
    assert!(upload(&data[..data.len() - 1], 77).is_none());
}

#[test]
fn tolerates_one_millisecond_of_aac_edit_rounding_but_not_trimming() {
    let audio = TONE.windows(4).rposition(|name| name == b"elst").unwrap() + 12;
    for (timescale, delta, accepted) in [(1000i32, -1, true), (1000, 1, true), (100, 1, false), (1000, 2, false), (44100, 4410, false)] {
        let mut data = TONE.to_vec();
        let movie = at(TONE, b"mvhd") + 16;
        data[movie..movie + 4].copy_from_slice(&timescale.to_be_bytes());
        for (name, offset) in [(b"mvhd", 20), (b"tkhd", 24), (b"elst", 12)] {
            for (i, _) in TONE.windows(4).enumerate().filter(|(_, bytes)| bytes == name) {
                let pos = i + offset;
                let duration = 4 * timescale - if pos == audio { delta } else { 0 };
                data[pos..pos + 4].copy_from_slice(&duration.to_be_bytes());
            }
        }
        assert_eq!(upload(&data, 78).map(|reply| word(&reply, 2)), accepted.then_some(4_000_000), "scale {timescale}, difference {delta}");
    }
}
