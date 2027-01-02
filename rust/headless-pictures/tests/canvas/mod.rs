use std::borrow::Cow;

use telegram_headless_pictures::{Color, ColorSpace, Image, Picture, Rect, Renderer, Transform};

pub const PLAIN: Renderer = Renderer { output: ColorSpace::Srgb, linear: false };
pub const LINEAR: Renderer = Renderer { output: ColorSpace::Srgb, linear: true };

pub fn image(width: usize, height: usize, space: ColorSpace, pixels: Vec<u8>) -> Picture<'static> {
    Picture::image(Image { width, height, space, pixels: Cow::Owned(pixels) })
}

pub fn color(red: f64, green: f64, blue: f64, alpha: f64) -> Color {
    Color { space: ColorSpace::Srgb, components: [red, green, blue, alpha] }
}

pub fn bytes(renderer: Renderer, picture: &Picture<'_>, area: Rect) -> Vec<u8> {
    let image = renderer.image(picture, area).unwrap();
    let (width, height) = (area.max_x().ceil() - area.x.floor(), area.max_y().ceil() - area.y.floor());
    assert_eq!((image.width as f64, image.height as f64, image.space), (width, height, renderer.output));
    assert_eq!(image.pixels.len(), image.width * image.height * 4);
    image.pixels.into_owned()
}

pub fn moved(x: f64, y: f64) -> Transform {
    Transform { m11: 1.0, m12: 0.0, m21: 0.0, m22: 1.0, x, y }
}
