use std::cell::Cell;
use telegram_svg::color::{
    ColorPicture, FontFace, FontMetrics, FontReader, FontStyle, Image, Limits, PictureReader, PreparedTexture, Stats,
};
use telegram_svg::decode_data_uri;

pub const FRAME: &str = r#"viewBox="0 0 6 4""#;
pub const SRGB: &str = r#"color-interpolation-filters="sRGB""#;
pub const SMALL_STACK: usize = 1 << 19;

struct BlockFont;

impl FontFace for BlockFont {
    fn metrics(&self) -> FontMetrics {
        FontMetrics { is_italic: false, ascent: 1.0, descent: 0.5, x_height: 0.5 }
    }

    fn glyph(&self, scalar: char) -> Option<u32> {
        "abcdefAV\u{EA}\u{1EBF} \u{A0}".contains(scalar).then_some(u32::from(scalar))
    }

    fn advance(&self, _: u32) -> f32 {
        1.0
    }

    fn kerning(&self, first: u32, second: u32) -> f32 {
        if [first, second] == [65, 86] { -1.0 } else { 0.0 }
    }

    fn outline(&self, glyph: u32) -> Vec<Vec<[f32; 2]>> {
        if [32, 160].contains(&glyph) {
            return Vec::new();
        }
        let height = if glyph == 0x1EBF { 2.0 } else { 1.0 };
        let corners = [[0.0, 0.0], [0.0, height], [1.0, height], [1.0, 0.0], [0.0, 0.0]];
        vec![[corners[0]].into_iter().chain(corners.windows(2).flat_map(|edge| [edge[0], edge[1], edge[1]])).collect()]
    }
}

pub struct BlockFonts;

impl FontReader for BlockFonts {
    fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
        vec![Box::new(BlockFont)]
    }
}

pub struct NoFonts;

impl FontReader for NoFonts {
    fn fonts(&self, _: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
        Vec::new()
    }
}

pub struct Photo {
    file: Option<Vec<u8>>,
    size: [usize; 2],
    pixels: Vec<u8>,
}

impl Photo {
    pub fn of_any_file(size: [usize; 2], pixels: Vec<u8>) -> Self {
        Self { file: None, size, pixels }
    }

    pub fn of_file(file: &[u8], size: [usize; 2], pixels: Vec<u8>) -> Self {
        Self { file: Some(file.to_vec()), size, pixels }
    }
}

#[derive(Default)]
pub struct Album {
    photos: Vec<Photo>,
    needs: usize,
    pub asked: Cell<usize>,
}

impl Album {
    pub fn new(photos: Vec<Photo>, needs: usize) -> Self {
        Self { photos, needs, asked: Cell::new(0) }
    }
}

impl PictureReader for Album {
    fn picture(&self, uri: &[u8], allows: &mut dyn FnMut(usize) -> bool) -> Option<PreparedTexture<'_>> {
        let file = decode_data_uri(uri)?;
        self.asked.set(self.asked.get() + 1);
        let photo = self.photos.iter().find(|photo| photo.file.as_ref().is_none_or(|known| *known == file))?;
        if self.needs > 0 && !allows(self.needs) {
            return None;
        }
        PreparedTexture::new(photo.size, photo.size[0] * 4, &photo.pixels)
    }
}

pub fn file_in(body: impl AsRef<str>, frame: impl AsRef<str>) -> String {
    let names = r#"xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink""#;
    format!("<svg {names} {}>{}</svg>", frame.as_ref(), body.as_ref())
}

pub fn file(body: impl AsRef<str>) -> String {
    file_in(body, FRAME)
}

pub fn size(file: impl Into<Vec<u8>>, fonts: &dyn FontReader, album: Option<&Album>) -> Option<[f32; 2]> {
    let nothing = Album::default();
    let picture = ColorPicture::read(file.into()).ok()?;
    Some(picture.with_readers(Some(fonts), Some(album.unwrap_or(&nothing))).ok()?.size)
}

pub fn render(
    file: impl Into<Vec<u8>>,
    fonts: &dyn FontReader,
    album: Option<&Album>,
    scale: f64,
    limits: Limits,
) -> Option<(Image, Stats)> {
    let nothing = Album::default();
    let picture = ColorPicture::read(file.into()).ok()?;
    picture.with_readers(Some(fonts), Some(album.unwrap_or(&nothing))).ok()?.render_within(scale, limits).ok()
}

pub fn image(file: impl Into<Vec<u8>>) -> Option<Image> {
    render(file, &BlockFonts, None, 1.0, Limits::PICTURE).map(|(image, _)| image)
}

pub fn rows_of(image: &Image) -> Vec<Vec<String>> {
    let color = |pixel: &[u8]| [2, 1, 0, 3].map(|part| format!("{:02x}", pixel[part])).concat();
    image.pixels.chunks_exact(image.width * 4).map(|row| row.chunks_exact(4).map(color).collect()).collect()
}

pub fn letters(row: &[String]) -> String {
    let letter = |color: &String| match color.as_str() {
        "00000000" => ".".to_string(),
        "ff0000ff" => "R".to_string(),
        "00ff00ff" => "G".to_string(),
        "0000ffff" => "B".to_string(),
        "000000ff" => "K".to_string(),
        "ffffffff" => "W".to_string(),
        "80000080" => "r".to_string(),
        "00008080" => "b".to_string(),
        "00000080" => "k".to_string(),
        other => format!("<{other}>"),
    };
    row.iter().map(letter).collect()
}

pub fn colors_with(body: impl AsRef<str>, frame: impl AsRef<str>, album: Option<&Album>) -> Vec<Vec<String>> {
    let body = body.as_ref();
    let drawn = render(file_in(body, frame), &BlockFonts, album, 1.0, Limits::PICTURE);
    rows_of(&drawn.unwrap_or_else(|| panic!("no image of {body:.200}")).0)
}

pub fn colors_in(body: impl AsRef<str>, frame: impl AsRef<str>) -> Vec<Vec<String>> {
    colors_with(body, frame, None)
}

pub fn colors(body: impl AsRef<str>) -> Vec<Vec<String>> {
    colors_in(body, FRAME)
}

pub fn color(body: impl AsRef<str>) -> String {
    colors_in(body, r#"viewBox="0 0 1 1""#)[0][0].clone()
}

pub fn check_in<const ROWS: usize>(body: impl AsRef<str>, rows: [&str; ROWS], frame: impl AsRef<str>) {
    let drawn: Vec<_> = colors_in(&body, frame).iter().map(|row| letters(row)).collect();
    assert_eq!(drawn, rows, "{:.400}", body.as_ref());
}

pub fn check<const ROWS: usize>(body: impl AsRef<str>, rows: [&str; ROWS]) {
    check_in(body, rows, FRAME);
}

pub fn filter_in(steps: impl AsRef<str>, attributes: impl AsRef<str>) -> String {
    format!(r#"<filter id="f" {} {SRGB}>{}</filter>"#, attributes.as_ref(), steps.as_ref())
}

pub fn filter(steps: impl AsRef<str>) -> String {
    filter_in(steps, r#"x="-1" y="-1" width="6" height="4" filterUnits="userSpaceOnUse""#)
}

pub fn chain(count: usize, link: impl Fn(usize) -> String) -> String {
    (0..count).map(link).collect()
}

pub fn nested(open: impl AsRef<str>, inner: impl AsRef<str>, close: &str, count: usize) -> String {
    format!("{}{}{}", open.as_ref().repeat(count), inner.as_ref(), close.repeat(count))
}
