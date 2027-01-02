#![forbid(unsafe_code)]

mod colors;
mod inks;
mod limits;
mod writer;

use telegram_tiff_pictures::{Host, PhotoshopPicture, Size, TiffPicture};

struct Still;

impl Host for Still {
    fn decoded_jpeg(&self, _: &[u8], _: usize, _: usize) -> Option<Vec<u8>> {
        None
    }

    fn inflated_start(&self, _: &[u8], _: usize) -> Vec<u8> {
        Vec::new()
    }

    fn inflated_zlib(&self, _: &[u8], _: usize) -> Option<Vec<u8>> {
        None
    }
}

fn tiff_pixels(file: &[u8], width: Option<usize>) -> Vec<u8> {
    let picture = TiffPicture::new(file, 0).expect("a TIFF picture");
    let size = Size { width: width.unwrap_or(picture.width), height: picture.height };
    picture.premultiplied_bgra(size, false, &Still).expect("pixels")
}

fn photoshop_pixels(file: &[u8]) -> Vec<u8> {
    let picture = PhotoshopPicture::new(file).expect("a Photoshop picture");
    let size = Size { width: picture.width, height: picture.height };
    picture.premultiplied_bgra(size, false, &Still).expect("pixels")
}

fn error(got: &[u8], wanted: &[u8]) -> u8 {
    assert_eq!(got.len(), wanted.len());
    got.iter().zip(wanted).map(|(got, wanted)| got.abs_diff(*wanted)).max().expect("pixels")
}

fn half_clear(pixel: &[u8]) -> Vec<u8> {
    pixel.iter().map(|value| ((u16::from(*value) * 128 + 127) / 255) as u8).collect()
}

fn tetrahedron(place: [f64; 3], cell: [i64; 3], color: impl Fn([i64; 3]) -> [f64; 3]) -> [f64; 3] {
    let mut legs: [(f64, usize); 3] = std::array::from_fn(|axis| (place[axis] - cell[axis] as f64, axis));
    legs.sort_by(|a, b| b.0.total_cmp(&a.0));
    let mut corner = cell;
    let mut from = color(corner);
    let mut result = from;
    for (part, axis) in legs {
        corner[axis] += 1;
        let to = color(corner);
        for channel in 0..3 {
            result[channel] += (to[channel] - from[channel]) * part;
        }
        from = to;
    }
    result
}
