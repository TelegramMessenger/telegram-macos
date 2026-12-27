use telegram_sound::{
    Decoder, Encoder, FRAME, LARGEST_PACKET, LARGEST_SOUND, Message, Rate, Reader, checksum, stored_samples, trim,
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

fn file(position: i64) -> Vec<u8> {
    let mut file = Vec::new();
    let mut message = Message::new(7, 312, "", &mut file);
    message.write(&[1; 2 * FRAME], &mut Quiet(3), &mut file);
    let last = file.len();
    message.flush(&mut file);
    file[last + 6..last + 14].copy_from_slice(&position.to_le_bytes());
    file[last + 22..last + 26].fill(0);
    let sum = checksum(0, &file[last..]);
    file[last + 22..last + 26].copy_from_slice(&sum.to_le_bytes());
    file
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
