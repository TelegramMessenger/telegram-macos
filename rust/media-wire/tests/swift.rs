use telegram_media_wire::{Kind, command};

#[allow(dead_code)]
#[path = "../examples/compare.rs"]
mod compare;

/// Kind, request and what `MediaDecodeCommand(kind, data)` of the app made of it (`compare.py --record`),
/// with every value it read.
#[test]
fn swift_requests() {
    let mut count = 0;
    for case in include_str!("swift.txt").lines() {
        let mut fields = case.split('|');
        let kind = fields.next().unwrap().parse().unwrap();
        let hex = fields.next().unwrap();
        let data: Vec<u8> =
            (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect();
        assert_eq!(Some(compare::line(kind, &data).as_str()), fields.next(), "{case}");
        if let Some(command) = Kind::new(kind).and_then(|kind| command(kind, &data)) {
            assert_eq!(command.data().as_deref(), Some(&data[..]), "{case}");
        }
        count += 1;
    }
    assert!(count > 40);
}

#[test]
fn cut_and_longer_requests_are_refused() {
    let mut open = [0, 0, 0, 0, 0, 0, 0, 1].repeat(2);
    open.extend([1, 0, 1]);
    assert!(command(Kind::Open, &open).is_some());
    for length in 0..open.len() {
        assert_eq!(command(Kind::Open, &open[..length]), None);
    }
    open.push(0);
    assert_eq!(command(Kind::Open, &open), None);
}

#[test]
fn counts_and_limits() {
    let mut read = vec![0, 0, 0, 0, 0, 0, 0, 1];
    read.extend(u32::MAX.to_be_bytes());
    assert_eq!(command(Kind::Read, &read), None);
    assert_eq!(command(Kind::Metadata, &u32::MAX.to_be_bytes()), None);
    assert_eq!(Kind::new(0), None);
    assert_eq!(Kind::new(15), None);
    assert_eq!(Kind::new(u32::MAX), None);
}

#[test]
fn the_smallest_picture_of_an_encoding() {
    let picture = |width: u32, height: u32| {
        let mut data = 1i64.to_be_bytes().to_vec();
        data.push(1);
        data.extend([width, height, 30_000, 60, 30_000, 1_000_000].map(u32::to_be_bytes).concat());
        data.extend([0, 0]);
        command(Kind::Encode, &data).is_some()
    };
    assert!(picture(16, 16));
    assert!(!picture(14, 16) && !picture(16, 14) && !picture(17, 16));
}
