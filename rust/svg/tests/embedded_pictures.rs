#[path = "support/recorded.rs"]
mod recorded;

use std::cell::Cell;
use telegram_svg::{
    Error,
    color::{ColorPicture, FontFace, FontReader, FontStyle, PictureReader, PreparedTexture},
};

const POSTCARD: &[u8] = include_bytes!("embedded-pictures/01-postcard.svg");
const CUTOUT: &[u8] = include_bytes!("embedded-pictures/02-cutout.svg");
const TILE_SHEET: &[u8] = include_bytes!("embedded-pictures/03-tile-sheet.svg");
const GALLERY: &[u8] = include_bytes!("embedded-pictures/04-gallery.svg");
const INTRINSIC: &[u8] = include_bytes!("embedded-pictures/05-intrinsic-root.svg");
const WITNESS: &[u8] = include_bytes!("embedded-pictures/06-witness.svg");
const SMOOTH: &[u8] = include_bytes!("embedded-pictures/06-witness-smooth.svg");
const SIDES: [f64; 3] = [256.0, 512.0, 1024.0];

struct Resource<'a> {
    uri: &'a [u8],
    size: [usize; 2],
    stride: usize,
    data: Vec<u8>,
}

impl Resource<'_> {
    fn witness() -> Self {
        Self {
            uri: picture_uri(WITNESS),
            size: [2, 2],
            stride: 16,
            data: [
                14, 41, 249, 255, 0, 0, 128, 128, 0x9d, 0x9d, 0x9d, 0x9d, 0x9d, 0x9d, 0x9d, 0x9d, 35, 55, 0, 64, 0, 0,
                0, 0, 0x9d, 0x9d, 0x9d, 0x9d, 0x9d, 0x9d, 0x9d, 0x9d,
            ]
            .to_vec(),
        }
    }

    fn pixels(svg: &'static [u8], size: [usize; 2], padding: usize, palette: [[usize; 3]; 2]) -> Self {
        let [width, height] = size;
        let stride = width * 4 + padding;
        let mut data = Vec::with_capacity(stride * height);
        let wide = width as i64;
        let high = height as i64;
        for row in 0..height {
            for column in 0..width {
                let u = 2 * column as i64 - wide;
                let v = 2 * row as i64 - high;
                let inside = u * u * high * high + v * v * wide * wide < wide * wide * high * high / 2;
                let stripe = ((column / (width / 11).max(1)) ^ (row / (height / 9).max(1))) & 1;
                let [r, g, b] = palette[stripe];
                let red = (r * (height - row) + 212 * row) / height;
                let green = (g * column + 114 * (width - column)) / width;
                let blue = (b * column + 227 * (width - column)) / width;
                let alpha = if inside {
                    245 - row * 75 / height
                } else if stripe == 1 {
                    96
                } else {
                    0
                };
                data.extend([blue, green, red].map(|value| ((value * alpha + 127) / 255) as u8));
                data.push(alpha as u8);
            }
            data.resize(data.len() + padding, 0x9d);
        }
        Self { uri: picture_uri(svg), size, stride, data }
    }
}

fn picture_uri(xml: &[u8]) -> &[u8] {
    let marker = b"data:image/png;base64,";
    let start = xml.windows(marker.len()).position(|part| part == marker).expect("an inline picture");
    let end = xml[start..].iter().position(|&byte| byte == b'"').expect("the end of the picture URI");
    &xml[start..][..end]
}

struct TestReader<const N: usize> {
    images: [Resource<'static>; N],
    calls: Cell<usize>,
}

impl<const N: usize> PictureReader for TestReader<N> {
    fn picture(&self, uri: &[u8], allows: &mut dyn FnMut(usize) -> bool) -> Option<PreparedTexture<'_>> {
        let resource = self.images.iter().find(|item| item.uri == uri)?;
        if !allows(resource.size[0] * resource.size[1]) {
            return None;
        }
        self.calls.set(self.calls.get() + 1);
        PreparedTexture::new(resource.size, resource.stride, &resource.data)
    }
}

#[test]
fn prepared_embedded_pictures_match_swift() {
    let images = [
        Resource::pixels(POSTCARD, [81, 57], 0, [[231, 190, 128], [194, 91, 150]]),
        Resource::pixels(CUTOUT, [129, 91], 20, [[238, 188, 91], [62, 177, 146]]),
        Resource::pixels(TILE_SHEET, [457, 303], 0, [[208, 162, 100], [60, 111, 168]]),
        Resource::witness(),
    ];
    let reader = TestReader { images, calls: Cell::new(0) };
    let cases = [
        ("postcard", POSTCARD, &SIDES[..], 0, 1),
        ("cutout", CUTOUT, &SIDES, 0, 2),
        ("tile sheet", TILE_SHEET, &SIDES, 0, 1),
        ("gallery", GALLERY, &SIDES, 0, 3),
        ("intrinsic size", INTRINSIC, &SIDES, 1, 1),
        ("nearest witness", WITNESS, &[2.0, 8.0], 0, 1),
        ("smooth witness", SMOOTH, &[8.0], 0, 1),
    ];
    let groups = cases
        .into_iter()
        .map(|(name, svg, sides, setup, draw)| (name, sides.iter().map(|&side| (svg, side, setup, draw)).collect()))
        .collect();
    assert_eq!(
        recorded::compare(
            include_str!("embedded-pictures/answers.txt"),
            groups,
            |_| false,
            |&(xml, side, setup, draw)| {
                reader.calls.set(0);
                let picture = ColorPicture::read(xml.to_vec()).expect("read ordinary artwork");
                let prepared = picture.with_picture_reader(&reader).expect("prepare ordinary artwork");
                assert_eq!(reader.calls.get(), setup);
                let [width, height] = prepared.size.map(f64::from);
                let first = prepared.image(side / width.max(height)).expect("render ordinary artwork");
                assert_eq!(reader.calls.get() - setup, draw);
                let mut bytes = Vec::with_capacity(8 + first.pixels.len());
                bytes.extend((first.width as u32).to_le_bytes());
                bytes.extend((first.height as u32).to_le_bytes());
                bytes.extend(first.pixels);
                bytes
            },
        ),
        18
    );
}

#[test]
fn an_embedded_picture_still_falls_back_without_a_reader() {
    let picture = ColorPicture::read(POSTCARD.to_vec()).expect("read the postcard");
    assert!(matches!(picture.image(1.0), Err(Error::LeftOut)));
}

#[test]
fn a_shields_badge_keeps_its_inline_logo() {
    struct NoFonts;
    impl FontReader for NoFonts {
        fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
            Vec::new()
        }
    }

    let badge = include_bytes!("embedded-pictures/07-shields-build-passing.svg");
    let picture = ColorPicture::read(badge.to_vec()).unwrap();
    let reader = TestReader { images: [], calls: Cell::new(0) };
    let image = picture.with_readers(Some(&NoFonts), Some(&reader)).unwrap().image(1.0).unwrap();
    assert_eq!([image.width, image.height], [105, 20]);
    let pixel = |x, y| {
        let start = (y * image.width + x) * 4;
        &image.pixels[start..start + 4]
    };
    assert!(pixel(11, 5)[0] > 225, "top of the logo: {:?}", pixel(11, 5));
    assert!(pixel(7, 6)[0] > 225, "left edge of the logo: {:?}", pixel(7, 6));
    assert!(pixel(12, 9)[0] < 100, "opening in the logo: {:?}", pixel(12, 9));
    assert!(pixel(102, 3)[1] > 170, "green status background: {:?}", pixel(102, 3));
}

#[test]
fn a_measured_image_uses_the_frame_ratio_for_the_missing_side() {
    let reader = TestReader { images: [Resource::witness()], calls: Cell::new(0) };
    let uri = std::str::from_utf8(picture_uri(WITNESS)).unwrap();
    let svg = format!(r#"<svg height="41"><image width="64" height="41" href="{uri}"/></svg>"#);
    let picture = ColorPicture::read(svg.into_bytes()).unwrap();
    let prepared = picture.with_picture_reader(&reader).unwrap();
    let image = prepared.image(64.0 / f64::from(prepared.size[0])).unwrap();
    assert_eq!([image.width, image.height], [64, 42]);
    assert_eq!(prepared.size, [63.999996, 41.0]);
}
