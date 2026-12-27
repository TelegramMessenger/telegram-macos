use telegram_jpeg_2000::{Image, Limits, Options, Picture};

#[derive(Default)]
struct Count {
    work: usize,
    bytes: usize,
}
impl Limits for Count {
    fn spend(&mut self, work: usize) -> bool {
        self.work += work;
        true
    }
    fn hold(&mut self, bytes: usize) -> bool {
        self.bytes = self.bytes.max(bytes);
        true
    }
}

fn segment(marker: u8, body: &[u8]) -> Vec<u8> {
    [&[0xff, marker], &(body.len() as u16 + 2).to_be_bytes()[..], body].concat()
}

fn stream(side: u8, depth: u8, precinct: u8, changes: &[[u8; 7]], data: &[u8]) -> Vec<u8> {
    let side = [0, 0, 0, side];
    let none = [0; 8];
    let size = [&[0, 0][..], &side, &side, &none, &side, &side, &none, &[0, 1, depth - 1, 1, 1]].concat();
    let mut bytes = [&[0xff, 0x4f][..], &segment(0x51, &size)].concat();
    bytes.extend(segment(0x52, &[1, 0, 0, 1, 0, 0, 0, 0, 0, 1, precinct]));
    bytes.extend(segment(0x5c, &[0x40, 0x48]));
    if !changes.is_empty() {
        bytes.extend(segment(0x5f, changes.as_flattened()));
    }
    let length = (data.len() as u32 + 14).to_be_bytes();
    bytes.extend([&segment(0x90, &[&[0, 0][..], &length, &[0, 1]].concat())[..], &[0xff, 0x93], data].concat());
    bytes
}

fn part(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&(body.len() as u32 + 8).to_be_bytes()[..], name, body].concat()
}

fn decode(bytes: &[u8]) -> (Option<Picture>, Count) {
    let mut count = Count::default();
    (Image::open(bytes).and_then(|image| image.decode(Options::default(), &mut count)), count)
}

#[test]
fn each_look_at_a_precinct_is_counted() {
    let data = [0; 8192];
    let (picture, once) = decode(&stream(64, 8, 0, &[], &data));
    assert!(picture.is_some());
    for order in 0..5 {
        for layers in [0, 1] {
            let (picture, count) = decode(&stream(64, 8, 0, &[[0, 0, 0, layers, 1, 1, order]; 250], &data));
            assert!(picture.is_some());
            assert!(order < 2 && layers == 0 || count.work > once.work + 249 * 64 * 64, "{order} {layers}");
        }
    }
    assert!(decode(&stream(64, 8, 0, &[[0, 0, 0, 1, 1, 1, 0]; 257], &data)).0.is_none());
}

#[test]
fn small_precincts_count_all_their_memory() {
    let (picture, many) = decode(&stream(64, 8, 0, &[], &[0x80; 4096]));
    assert!(picture.is_some());
    let (_, few) = decode(&stream(64, 8, 0xff, &[], &[0x80; 4096]));
    assert!(many.bytes > few.bytes + 64 * 64 * 700);
}

#[test]
fn changes_that_name_nothing_are_passed_over() {
    for order in 0..5 {
        for change in [[5, 0, 0, 1, 1, 1, order], [0, 9, 0, 1, 1, 3, order], [30, 7, 0, 1, 2, 3, order]] {
            assert!(decode(&stream(8, 8, 0xff, &[change], &[0; 9])).0.is_some());
        }
    }
}

#[test]
fn a_file_with_a_million_channels_takes_no_more_memory() {
    let color = part(b"colr", &[1, 0, 0, 0, 0, 0, 17]);
    let palette = part(b"pclr", &[0, 1, 1, 7, 9]);
    let channels = part(b"cmap", [0; 4].repeat(1 << 20).as_slice());
    let uses = part(b"cdef", &[&[0, 0][..], &[0xff, 0xff, 0, 1, 0, 0].repeat(1 << 20)].concat());
    let header = part(b"jp2h", &[color, palette, channels, uses].concat());
    let code = part(b"jp2c", &stream(8, 16, 0xff, &[], &[0; 9]));
    let (picture, count) = decode(&[part(b"jP  ", b"\r\n\x87\n"), header, code].concat());
    assert_eq!(picture.unwrap().samples, [128; 64]);
    assert!(count.bytes < 1 << 16);
}
