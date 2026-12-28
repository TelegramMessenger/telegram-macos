use telegram_jpeg_2000::{Colors, Image, Limits, Options, Picture};

const FOUR: [u8; 142] = *b"\xffO\xffQ\x002\0\0\0\0\0\x04\0\0\0\x02\0\0\0\0\0\0\0\0\0\0\0\x04\0\0\0\x02\0\0\0\0\0\0\0\0\0\x04\x07\x01\x01\x07\x01\x01\x07\x01\x01\x07\x01\x01\xffR\0\x0c\0\0\0\x01\0\0\x04\x04\0\x01\xff\x5c\0\x04@@\xff\x90\0\x0a\0\0\0\0\0B\0\x01\xff\x93\xdf\x80X\x16\xf9\x96m\xd0\xc4\xc4\xa3*D\x7f\xdf\x80H\x07\x9f\xef\xc6\x9f\x10bp\x87\xdf\x80P\x0c8\x81\xdf\xd4\x07\x22\x0b\xfe\x16\xdf\x80P\x16\xb1[\x851\x11\xc1\x8d\x94\x12\xff\xd9";
const FIRST: [u8; 8] = [255, 200, 100, 0, 10, 20, 30, 40];
const SECOND: [u8; 8] = [0, 50, 100, 150, 200, 250, 60, 70];
const THIRD: [u8; 8] = [7, 77, 177, 255, 0, 90, 80, 70];
const FOURTH: [u8; 8] = [255, 128, 64, 0, 32, 200, 100, 255];
const INDICES: [u8; 94] = *b"\xffO\xffQ\0)\0\0\0\0\0\x04\0\0\0\x02\0\0\0\0\0\0\0\0\0\0\0\x04\0\0\0\x02\0\0\0\0\0\0\0\0\0\x01\x07\x01\x01\xffR\0\x0c\0\0\0\x01\0\0\x04\x04\0\x01\xff\x5c\0\x04@@\xff\x90\0\x0a\0\0\0\0\0\x1b\0\x01\xff\x93\xdf\x80P\x07\x99-=\x846x\xf5;\x9a\xff\xd9";
const CHROMA: [u8; 111] = *b"\xffO\xffQ\0/\0\0\0\0\0\x04\0\0\0\x02\0\0\0\0\0\0\0\0\0\0\0\x04\0\0\0\x02\0\0\0\0\0\0\0\0\0\x03\x07\x01\x01\x07\x02\x02\x07\x02\x02\xffR\0\x0c\0\0\0\x01\0\0\x04\x04\0\x01\xff\x5c\0\x04@@\xff\x90\0\x0a\0\0\0\0\0&\0\x01\xff\x93\xcf\xb4$\x0c\x06\xc7U\x94v\x1c\x9c\xa2\xc7\xd4\x06\x09\xf7\x7f\xcf\xb4\x0c\x01FO\xff\xd9";

struct Free;
impl Limits for Free {
    fn spend(&mut self, _: usize) -> bool {
        true
    }
    fn hold(&mut self, _: usize) -> bool {
        true
    }
}

fn part(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&(body.len() as u32 + 8).to_be_bytes()[..], name, body].concat()
}

fn file(space: u8, more: &[Vec<u8>], stream: &[u8]) -> Vec<u8> {
    let color = part(b"colr", &[1, 0, 0, 0, 0, 0, space]);
    let header = part(b"jp2h", &[color, more.concat()].concat());
    [part(b"jP  ", b"\r\n\x87\n"), header, part(b"jp2c", stream)].concat()
}

fn uses(entries: &[[u8; 3]]) -> Vec<u8> {
    let entries = entries.iter().flat_map(|&[channel, kind, color]| [0, channel, 0, kind, 0, color]);
    part(b"cdef", &[0, 0].into_iter().chain(entries).collect::<Vec<_>>())
}

fn decode(bytes: &[u8], options: Options) -> Picture {
    Image::open(bytes).and_then(|image| image.decode(options, &mut Free)).unwrap()
}

fn mixed(channels: &[[u8; 8]]) -> Vec<u8> {
    (0..8).flat_map(|i| channels.iter().map(move |channel| channel[i])).collect()
}

#[test]
fn channels_take_their_places_as_colors_and_opacity() {
    let plain = decode(&FOUR, Options::default());
    assert_eq!((plain.width, plain.height, plain.channels, plain.colors), (4, 2, 4, Some(Colors::Cmyk)));
    assert_eq!(plain.samples, mixed(&[FIRST, SECOND, THIRD, FOURTH]));
    assert!(plain.opacity.is_none());
    for kind in [1, 2] {
        let turned = uses(&[[0, 0, 3], [1, 0, 2], [2, 0, 1], [3, kind, 0]]);
        let picture = decode(&file(16, &[turned], &FOUR), Options::default());
        assert_eq!((picture.channels, picture.colors, picture.premultiplied), (3, Some(Colors::Rgb), kind == 2));
        assert_eq!(picture.samples, mixed(&[THIRD, SECOND, FIRST]));
        assert_eq!(picture.opacity.as_deref(), Some(&FOURTH[..]));
    }
    let two = decode(&FOUR, Options { channels: Some(2), ..Options::default() });
    assert_eq!((two.channels, two.colors, two.samples), (2, None, mixed(&[FIRST, SECOND])));
}

#[test]
fn palettes_give_colors_unless_the_caller_wants_the_indices() {
    let table = [[1, 2, 3], [40, 50, 60], [255, 0, 9], [70, 80, 90]];
    let palette = part(b"pclr", &[&[0, 4, 3, 7, 7, 7][..], table.as_flattened()].concat());
    let map = part(b"cmap", &[0, 0, 1, 0, 0, 0, 1, 1, 0, 0, 1, 2]);
    let bytes = file(16, &[palette, map], &INDICES);
    for halvings in [0, 1] {
        let picture = decode(&bytes, Options { halvings, ..Options::default() });
        assert_eq!((picture.width, picture.height, picture.colors), (4, 2, Some(Colors::Rgb)));
        assert_eq!(picture.samples, [0, 1, 2, 3, 3, 2, 1, 0].map(|i| table[i]).as_flattened());
        let raw = decode(&bytes, Options { halvings, indices: true, channels: Some(1) });
        assert_eq!((raw.channels, raw.samples), (1, vec![0, 1, 2, 3, 3, 2, 1, 0]));
    }
}

#[test]
fn small_chroma_is_stretched_and_becomes_red_green_and_blue() {
    let expected = [
        [200, 62, 33],
        [250, 112, 83],
        [77, 251, 255],
        [127, 255, 255],
        [150, 12, 0],
        [160, 22, 0],
        [0, 121, 126],
        [0, 131, 136],
    ];
    for bytes in [CHROMA.to_vec(), file(18, &[], &CHROMA)] {
        let picture = decode(&bytes, Options::default());
        assert_eq!((picture.channels, picture.colors), (3, Some(Colors::Rgb)));
        let samples = picture.samples.as_chunks::<3>().0;
        for (own, answer) in samples.iter().zip(&expected) {
            assert!(own.iter().zip(answer).all(|(a, b): (&u8, &u8)| a.abs_diff(*b) <= 1), "{own:?} {answer:?}");
        }
    }
}
