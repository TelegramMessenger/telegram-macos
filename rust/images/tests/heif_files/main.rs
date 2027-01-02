#![forbid(unsafe_code)]

mod canvas;
mod damage;
mod files;
mod limits;
mod writer;

use telegram_images::heif::Picture;
use writer::Property;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Shown {
    kind: &'static str,
    width: i64,
    height: i64,
    orientation: usize,
    has_alpha: bool,
}

const PHOTO: Shown = Shown { kind: "public.heic", width: 96, height: 64, orientation: 1, has_alpha: false };

fn shown(bytes: &[u8]) -> Option<Shown> {
    let picture = Picture::parse(bytes).ok()?;
    let Picture { kind, width, height, orientation, .. } = picture;
    Some(Shown { kind, width, height, orientation, has_alpha: picture.alpha.is_some() })
}

fn sample(name: &str) -> Vec<u8> {
    let folder =
        concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/ImageDecodeXPC/Tests/ImageDecodeHEIFTests/Samples/");
    std::fs::read(folder.to_owned() + name).expect(name)
}

fn turn(quarters: u8) -> Property {
    (*b"irot", vec![quarters])
}

fn mirror(axis: u8) -> Property {
    (*b"imir", vec![axis])
}
