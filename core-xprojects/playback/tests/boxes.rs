use client_playback::answer;

fn request(command: u64, id: u64, fields: &[&[u8]]) -> Vec<u8> {
    [&command.to_le_bytes()[..], &id.to_le_bytes()].into_iter().chain(fields.iter().copied()).flatten().copied().collect()
}

fn word(bytes: &[u8], index: usize) -> u64 {
    u64::from_le_bytes(bytes[index * 8..index * 8 + 8].try_into().unwrap())
}

fn open(data: &[u8], id: u64) -> Option<usize> {
    let body = request(1, id, &[&(data.len() as u64).to_le_bytes(), &64u32.to_le_bytes(), &30u32.to_le_bytes()]);
    let mut reply = answer(&body)?;
    for _ in 0..40 {
        if word(&reply, 0) == 0 {
            return Some(reply.len());
        }
        let (offset, length) = (word(&reply, 1) as usize, word(&reply, 2) as usize);
        answer(&request(2, id, &[&(offset as u64).to_le_bytes(), &data[offset..offset + length]]))?;
        reply = answer(&request(3, id, &[]))?;
    }
    panic!("the file was not read to its end")
}

fn bx(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&(8 + body.len() as u32).to_be_bytes()[..], name, body].concat()
}

fn tone() -> Vec<u8> {
    std::fs::read("tests/media/tone.mp4").unwrap()
}

fn header() -> (Vec<u8>, u32) {
    let source = tone();
    let (mut kept, mut at) = (Vec::new(), 0);
    while at < source.len() {
        let size = u32::from_be_bytes(source[at..at + 4].try_into().unwrap()) as usize;
        if [&b"ftyp"[..], b"moov"].contains(&&source[at + 4..at + 8]) {
            kept.extend_from_slice(&source[at..at + size]);
        }
        at += size;
    }
    let track = kept.windows(4).position(|window| window == b"tkhd").unwrap() + 16;
    let track = u32::from_be_bytes(kept[track..track + 4].try_into().unwrap());
    (kept, track)
}

fn piece(track: u32, inner: &[u8]) -> Vec<u8> {
    bx(b"moof", &[bx(b"mfhd", &[0, 0, 0, 0, 0, 0, 0, 1]), bx(b"traf", &[&bx(b"tfhd", &[&[0, 2, 0, 0][..], &track.to_be_bytes()].concat())[..], inner].concat())].concat())
}

fn run(count: u32) -> Vec<u8> {
    bx(b"trun", &[&[0; 4][..], &count.to_be_bytes()].concat())
}

fn with_piece(inner: &[u8], padding: usize) -> Vec<u8> {
    let (start, track) = header();
    [&start[..], &piece(track, inner), &bx(b"free", &vec![0; padding])].concat()
}

#[test]
fn opens_a_file_with_almost_as_many_samples_as_the_limit() {
    assert!(open(&with_piece(&run(4_190_000), 5 << 20), 12).is_some());
}

#[test]
fn refuses_one_sample_more_than_the_limit() {
    assert_eq!(open(&with_piece(&run(4_194_304), 5 << 20), 13), None);
}

#[test]
fn refuses_more_samples_than_the_file_has_bytes() {
    assert_eq!(open(&with_piece(&run(100_000), 0), 14), None);
}

#[test]
fn refuses_pieces_that_add_up_above_the_limit() {
    let (start, track) = header();
    let pieces: Vec<u8> = (0..420).flat_map(|_| piece(track, &run(10_000))).collect();
    assert_eq!(open(&[&start[..], &pieces, &bx(b"free", &vec![0; 5 << 20])].concat(), 15), None);
}

#[test]
fn a_video_in_many_pieces_opens() {
    let (start, track) = header();
    let pieces: Vec<u8> = (0..600).flat_map(|_| piece(track, &run(1000))).collect();
    assert!(open(&[&start[..], &pieces, &bx(b"mdat", &vec![0; 1 << 20])].concat(), 17).is_some());
}
