use telegram_svg::{Command, Playback, prepared_size};

const HEADER: [u8; 8] = [1, 2, 0, 0, 3, 0, 0, 0];

fn part(start: &[u8], values: &[f32], end: &[u8]) -> Vec<u8> {
    let values = values.iter().flat_map(|value| value.to_le_bytes());
    start.iter().copied().chain(values).chain(end.iter().copied()).collect()
}

fn with_header(part: &[u8]) -> Vec<u8> {
    [&HEADER, part].concat()
}

#[test]
fn a_picture_has_a_size() {
    for count in 0..8 {
        assert!(Playback::new(&HEADER[..count]).is_none());
    }
    for index in [0, 4] {
        for sign in [0, 128] {
            let mut header = HEADER;
            header[index..index + 4].copy_from_slice(&[0, 0, 0, sign]);
            assert!(Playback::new(&header).is_none());
        }
    }
    let playback = Playback::new(&HEADER).expect("a header");
    assert_eq!((playback.width, playback.height, playback.is_at_end()), (513, 3, true));
    assert_eq!(prepared_size(&HEADER), Some((513, 3)));
}

#[test]
fn commands_are_read_whole_or_not_at_all() {
    let stroke = Command::StrokeStyle { opacity: 220, miter_limit: 4.0, width: 1.5, cap: 2, join: 1 };
    let commands = [
        (part(&[1, 128], &[], &[]), Command::FillStyle(128)),
        (part(&[2, 220], &[4.0, 1.5], &[2, 1]), stroke),
        (part(&[3], &[], &[]), Command::BeginPath),
        (part(&[4], &[-1.0, 2.0], &[]), Command::Move([-1.0, 2.0])),
        (part(&[5], &[3.0, -4.0], &[]), Command::Line([3.0, -4.0])),
        (part(&[6], &[1.0, 2.0, 3.0, 4.0, 5.0, 6.0], &[]), Command::Curve([1.0, 2.0, 3.0, 4.0, 5.0, 6.0])),
        (part(&[7], &[], &[]), Command::Close),
        (part(&[8], &[], &[]), Command::EvenOddFill),
        (part(&[9], &[], &[]), Command::Fill),
        (part(&[10], &[], &[]), Command::Stroke),
    ];
    let all: Vec<u8> = commands.iter().flat_map(|(part, _)| part.clone()).collect();
    let all = with_header(&all);
    let mut playback = Playback::new(&all).expect("a header");
    for (part, expected) in &commands {
        for count in 1..part.len() {
            let cut = with_header(&part[..count]);
            let mut playback = Playback::new(&cut).expect("a header");
            assert_eq!(playback.next(), None);
            assert!(!playback.is_at_end());
        }
        assert_eq!(playback.next().as_ref(), Some(expected));
    }
    assert!(playback.is_at_end());
    assert_eq!(playback.next(), None);
    assert_eq!(prepared_size(&all), Some((513, 3)));
}

#[test]
fn damaged_commands_are_refused() {
    let mut parts = vec![vec![0], vec![11], vec![255]];
    parts.extend([[3, 0], [0, 3]].map(|ends| part(&[2, 0], &[1.0, 2.0], &ends)));
    for value in [f32::INFINITY, f32::NEG_INFINITY, f32::NAN] {
        parts.push(part(&[6], &[1.0, 2.0, 3.0, 4.0, 5.0, value], &[]));
        parts.push(part(&[2, 1], &[value, 2.0], &[0, 1]));
    }
    for part in parts {
        let data = with_header(&part);
        assert_eq!(Playback::new(&data).expect("a header").next(), None);
        assert_eq!(prepared_size(&data), None);
    }
}

#[test]
fn far_places_can_be_played_but_are_not_accepted_from_a_helper() {
    let edge = part(&[4], &[-1_000_000.0, 1_000_000.0], &[]);
    assert!(prepared_size(&with_header(&edge)).is_some());
    for value in [1_000_000f32.next_up(), -1_000_000f32.next_up(), f32::MAX] {
        let data = with_header(&[edge.clone(), part(&[5], &[value, 0.0], &[])].concat());
        let playback = Playback::new(&data).expect("a header");
        assert_eq!(playback.last(), Some(Command::Line([value, 0.0])));
        assert_eq!(prepared_size(&data), None);
    }
}
