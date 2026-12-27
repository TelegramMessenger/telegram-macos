mod affine;
mod budget;
mod canvas;
mod clip_shape;
mod effect;
mod film;
mod filter;
mod frame;
mod geometry;
mod gradient;
mod kept;
mod letters;
mod look;
mod marker;
mod paint;
mod painter;
mod pattern;
mod pixels;
mod recipe;
mod region;
mod shade;
mod sheet;
mod sweep;
mod texture;
mod tint;
mod tree;
mod window;
mod words;

pub use crate::matrix::Matrix;
pub use budget::Limits;
pub use canvas::Image;
pub use frame::Frame;
pub use letters::{Baseline, Family, LetterLook};
pub use look::{Look, Own};
pub use paint::{Ink, Paint, Reference};
pub use tint::Tint;
pub use tree::{Declaration, Element, Span, Tree};
pub use words::{Blend, Kind, Name};

use crate::memory::Error;
use crate::number::{Reach, pixels, starts_number};
use crate::scan::byte;

pub struct ColorPicture {
    pub tree: Tree,
    pub frame: Option<Frame>,
    pub size: Option<[f32; 2]>,
}

impl ColorPicture {
    pub fn read(file: Vec<u8>) -> Result<Self, Error> {
        let tree = Tree::read(file)?;
        let side = |name| {
            let value = tree.attribute(0, name).filter(|value| starts_number(byte(value, 0)) && !value.ends_with(b"%"));
            value.map_or(0.0, |value| pixels(value, look::FONT_SIZE, Reach::NONE))
        };
        let [mut width, mut height] = [side(Name::Width), side(Name::Height)];
        let frame = tree.attribute(0, Name::ViewBox).and_then(Frame::parse);
        match &frame {
            None if width <= 0.0 || height <= 0.0 => return Ok(Self { tree, frame, size: None }),
            None => {}
            Some(frame) => {
                let ratio = frame.size[0] / frame.size[1];
                if width <= 0.0 && height <= 0.0 {
                    [width, height] = frame.size;
                }
                if width <= 0.0 {
                    width = height * ratio;
                }
                if height <= 0.0 {
                    height = width / ratio;
                }
            }
        }
        if width > 0.0 && height > 0.0 && width.is_finite() && height.is_finite() {
            Ok(Self { tree, frame, size: Some([width, height]) })
        } else {
            Err(Error::Refused)
        }
    }

    pub fn image(&self, scale: f64) -> Result<Image, Error> {
        self.image_within(scale, Limits::PICTURE)
    }

    pub fn image_within(&self, scale: f64, limits: Limits) -> Result<Image, Error> {
        let size = self.size.ok_or(Error::LeftOut)?;
        painter::Painter::image(&self.tree, self.frame.as_ref(), size, scale, limits)
    }
}
