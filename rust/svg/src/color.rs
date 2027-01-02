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
mod noise;
mod paint;
mod painter;
mod pattern;
mod picture;
mod pixels;
mod recipe;
mod region;
mod shade;
mod sheet;
mod sweep;
mod text;
mod texture;
mod timing;
mod tint;
mod tree;
mod unicode;
mod window;
mod words;

pub use crate::matrix::Matrix;
pub use budget::{Limits, Stats};
pub use canvas::Image;
pub use frame::Frame;
pub use letters::{Baseline, Family, LetterLook};
pub use look::{Look, Own};
pub use paint::{Ink, Paint, Reference};
pub use picture::{PictureReader, PreparedTexture};
pub use text::{FontFace, FontMetrics, FontReader, FontStyle};
pub use tint::Tint;
pub use tree::{Declaration, Element, Span, Tree};
pub use words::{Blend, Kind, Name};

pub(crate) use tint::{degrees, fraction};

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
        let declared = root_size(&tree);
        let frame = tree.attribute(0, Name::ViewBox).and_then(Frame::parse);
        if frame.is_none() && declared.iter().any(|side| *side <= 0.0) {
            return Ok(Self { tree, frame, size: None });
        }
        let size = viewport(declared, frame).ok_or(Error::Refused)?;
        Ok(Self { tree, frame, size: Some(size) })
    }

    pub fn measure(&mut self) -> Result<[f32; 2], Error> {
        if let Some(size) = self.size {
            return Ok(size);
        }
        if self.tree.elements().iter().any(|element| matches!(element.kind, Kind::Image | Kind::Text)) {
            return Err(Error::LeftOut);
        }
        let (frame, size) = self.measured_frame(None)?;
        self.frame = Some(frame);
        self.size = Some(size);
        Ok(size)
    }

    fn measured_frame(&self, reader: Option<&dyn PictureReader>) -> Result<(Frame, [f32; 2]), Error> {
        let declared = root_size(&self.tree);
        let bounds = painter::Painter::picture_extent(&self.tree, declared, reader)?.ok_or(Error::LeftOut)?;
        let low = [bounds.left, bounds.top];
        let high = [bounds.right, bounds.bottom];
        let origin = [0, 1].map(|axis| if declared[axis] > 0.0 { 0.0 } else { low[axis] });
        let size = [0, 1].map(|axis| if declared[axis] > 0.0 { declared[axis] } else { high[axis] - low[axis] });
        if !size.iter().all(|side| *side > 0.0 && *side <= 8192.0) {
            return Err(Error::LeftOut);
        }
        let frame = Frame { origin, size };
        Ok((frame, viewport(declared, Some(frame)).ok_or(Error::LeftOut)?))
    }

    pub fn has_resources(&self) -> bool {
        self.tree.elements().iter().any(|element| matches!(element.kind, Kind::Text | Kind::Image))
    }

    pub fn image(&self, scale: f64) -> Result<Image, Error> {
        self.image_within(scale, Limits::PICTURE)
    }

    pub fn image_within(&self, scale: f64, limits: Limits) -> Result<Image, Error> {
        let size = self.size.ok_or(Error::LeftOut)?;
        painter::Painter::image(&self.tree, self.frame.as_ref(), size, scale, limits, None, None)
    }

    pub fn with_picture_reader<'a>(
        &'a self,
        reader: &'a dyn PictureReader,
    ) -> Result<ColorPictureWithReader<'a>, Error> {
        let (frame, size) = if let Some(size) = self.size {
            (self.frame, size)
        } else {
            if !self.tree.elements().iter().any(|element| element.kind == Kind::Image) {
                return Err(Error::LeftOut);
            }
            let (frame, size) = self.measured_frame(Some(reader))?;
            (Some(frame), size)
        };
        Ok(ColorPictureWithReader { tree: &self.tree, frame, size, reader })
    }

    pub fn with_font_reader<'a>(&'a self, fonts: &'a dyn FontReader) -> Result<ColorPictureWithFonts<'a>, Error> {
        let size = self.size.ok_or(Error::LeftOut)?;
        Ok(ColorPictureWithFonts { tree: &self.tree, frame: self.frame, size, fonts })
    }

    pub fn with_readers<'a>(
        &'a self,
        fonts: Option<&'a dyn FontReader>,
        pictures: Option<&'a dyn PictureReader>,
    ) -> Result<ColorPictureWithReaders<'a>, Error> {
        let (frame, size) = if let Some(size) = self.size {
            (self.frame, size)
        } else {
            let declared = root_size(&self.tree);
            let has_images = self.tree.elements().iter().any(|element| element.kind == Kind::Image);
            let whole = if has_images {
                match self.measured_frame_with(fonts, pictures, true) {
                    Ok(frame) => Some(frame),
                    Err(Error::LeftOut) => return Err(Error::LeftOut),
                    Err(_) => None,
                }
            } else {
                None
            };
            let picked = whole.filter(|frame| frame.size[0].max(frame.size[1]) <= 8192.0);
            let frame = match picked {
                Some(frame) => frame,
                None => match self.measured_frame_with(fonts, pictures, false) {
                    Ok(frame) => frame,
                    Err(Error::LeftOut) => return Err(Error::LeftOut),
                    Err(error) => whole.ok_or(error)?,
                },
            };
            let size = viewport(declared, Some(frame)).ok_or(Error::Refused)?;
            (Some(frame), size)
        };
        Ok(ColorPictureWithReaders { tree: &self.tree, frame, size, fonts, pictures })
    }

    fn measured_frame_with(
        &self,
        fonts: Option<&dyn FontReader>,
        pictures: Option<&dyn PictureReader>,
        has_pictures: bool,
    ) -> Result<Frame, Error> {
        let declared = root_size(&self.tree);
        let bounds = painter::Painter::extent(&self.tree, declared, fonts, pictures, has_pictures, false)?
            .ok_or(Error::Refused)?;
        let low = [bounds.left, bounds.top];
        let high = [bounds.right, bounds.bottom];
        let origin = [0, 1].map(|axis| if declared[axis] > 0.0 { 0.0 } else { low[axis] });
        let size = [0, 1].map(|axis| if declared[axis] > 0.0 { declared[axis] } else { high[axis] - low[axis] });
        if !size.iter().all(|side| *side > 0.0 && side.is_finite()) {
            return Err(Error::Refused);
        }
        Ok(Frame { origin, size })
    }
}

pub struct ColorPictureWithReader<'a> {
    tree: &'a Tree,
    frame: Option<Frame>,
    pub size: [f32; 2],
    reader: &'a dyn PictureReader,
}

impl ColorPictureWithReader<'_> {
    pub fn image(&self, scale: f64) -> Result<Image, Error> {
        self.image_within(scale, Limits::PICTURE)
    }

    pub fn image_within(&self, scale: f64, limits: Limits) -> Result<Image, Error> {
        painter::Painter::image(self.tree, self.frame.as_ref(), self.size, scale, limits, Some(self.reader), None)
    }
}

pub struct ColorPictureWithFonts<'a> {
    tree: &'a Tree,
    frame: Option<Frame>,
    pub size: [f32; 2],
    fonts: &'a dyn FontReader,
}

impl ColorPictureWithFonts<'_> {
    pub fn image(&self, scale: f64) -> Result<Image, Error> {
        self.image_within(scale, Limits::PICTURE)
    }

    pub fn image_within(&self, scale: f64, limits: Limits) -> Result<Image, Error> {
        painter::Painter::image(self.tree, self.frame.as_ref(), self.size, scale, limits, None, Some(self.fonts))
    }
}

pub struct ColorPictureWithReaders<'a> {
    tree: &'a Tree,
    frame: Option<Frame>,
    pub size: [f32; 2],
    fonts: Option<&'a dyn FontReader>,
    pictures: Option<&'a dyn PictureReader>,
}

impl ColorPictureWithReaders<'_> {
    pub fn frame(&self) -> Option<Frame> {
        self.frame
    }

    pub fn image(&self, scale: f64) -> Result<Image, Error> {
        self.image_within(scale, Limits::PICTURE)
    }

    pub fn image_within(&self, scale: f64, limits: Limits) -> Result<Image, Error> {
        self.render_within(scale, limits).map(|(image, _)| image)
    }

    pub fn probe_within(&self, scale: f64, limits: Limits) -> Result<(), Error> {
        painter::Painter::probe_resources(
            self.tree,
            self.frame.as_ref(),
            self.size,
            scale,
            limits,
            self.fonts,
            self.pictures,
        )
    }

    pub fn render_within(&self, scale: f64, limits: Limits) -> Result<(Image, Stats), Error> {
        painter::Painter::render_with_stats(
            self.tree,
            self.frame.as_ref(),
            self.size,
            scale,
            limits,
            self.fonts,
            self.pictures,
            false,
        )
    }
}

fn root_size(tree: &Tree) -> [f32; 2] {
    let styled = if tree.sets_shapes {
        let mut budget = budget::Budget::new(Limits::PICTURE);
        tree.declarations(0, |cost| budget.allows(cost))
    } else {
        None
    };
    let declarations = styled.as_deref().unwrap_or_else(|| tree.attributes(0));
    [Name::Width, Name::Height].map(|name| {
        let value = declarations
            .iter()
            .rfind(|item| item.name == name)
            .map(|item| tree.text(item.value()))
            .filter(|value| starts_number(byte(value, 0)) && !value.iter().any(|byte| b"%vV".contains(byte)));
        value.map_or(0.0, |value| pixels(value, look::FONT_SIZE, Reach::NONE))
    })
}

fn viewport([mut width, mut height]: [f32; 2], frame: Option<Frame>) -> Option<[f32; 2]> {
    if let Some(frame) = frame {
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
    (width > 0.0 && height > 0.0 && width.is_finite() && height.is_finite()).then_some([width, height])
}
