use super::ColorPicture;
use super::affine::Affine;
use super::budget::Hold;
use super::film::allows_pixels;
use super::frame::Frame;
use super::painter::{Painter, Spot};
use super::region::{Rect, Units};
use super::shade::Shade;
use super::texture::{Texture, TexturePixels};
use super::words::Name;
use crate::bounds::Bounds;
use crate::scan::{byte, starts_in_any_case};
use path_raster::Point;
use std::collections::HashMap;
use std::rc::Rc;

const MOST_PIXELS: usize = 1 << 24;
const READER_BYTES_PER_PIXEL: usize = 16;
const SVG_URI: &[u8] = b"data:image/svg+xml";
const MOST_SVG_URI_BYTES: usize = 1 << 16;
const LONGEST_SVG_SIDE: f64 = 512.0;

pub struct PreparedTexture<'a> {
    size: [usize; 2],
    stride: usize,
    bytes: &'a [u8],
}

impl<'a> PreparedTexture<'a> {
    pub fn new(size: [usize; 2], stride: usize, bytes: &'a [u8]) -> Option<Self> {
        let [width, height] = size;
        if !size.iter().all(|side| (1..=65536).contains(side))
            || !(width * 4..=1 << 24).contains(&stride)
            || bytes.len() < stride.checked_mul(height)?
        {
            return None;
        }
        Some(Self { size, stride, bytes })
    }
}

pub trait PictureReader {
    fn picture(&self, uri: &[u8], allows: &mut dyn FnMut(usize) -> bool) -> Option<PreparedTexture<'_>>;

    fn picture_with_limit(
        &self,
        uri: &[u8],
        _max_pixels: usize,
        allows: &mut dyn FnMut(usize) -> bool,
    ) -> Option<PreparedTexture<'_>> {
        self.picture(uri, allows)
    }
}

pub(super) struct Pictures<'a> {
    pub reader: Option<&'a dyn PictureReader>,
    pub has_pictures: bool,
    levels: HashMap<usize, Vec<Rc<TexturePixels>>>,
    remaining: usize,
}

impl<'a> Pictures<'a> {
    pub fn new(reader: Option<&'a dyn PictureReader>) -> Self {
        Self::with_flag(reader, true)
    }

    pub fn with_flag(reader: Option<&'a dyn PictureReader>, has_pictures: bool) -> Self {
        Self { reader, has_pictures, levels: HashMap::new(), remaining: MOST_PIXELS }
    }
}

impl Default for Pictures<'_> {
    fn default() -> Self {
        Self::new(None)
    }
}

impl<'a> Painter<'a> {
    fn read_picture(&mut self, index: usize) -> Option<TexturePixels> {
        let reader = self.pictures.reader?;
        let link = self.tree.attribute(index, Name::Href).or_else(|| self.tree.attribute(index, Name::XlinkHref))?;
        if !starts_in_any_case(link, 0, b"data:") || !self.canvas.budget.allows(link.len() / 4) {
            return None;
        }
        if starts_in_any_case(link, 0, SVG_URI) && matches!(byte(link, SVG_URI.len()), b';' | b',') {
            return self.read_vector_picture(link);
        }
        let max_pixels = self.pictures.remaining.min(self.canvas.budget.free_bytes() / READER_BYTES_PER_PIXEL);
        let mut reserved: Option<(usize, Hold)> = None;
        let mut allows = |count: usize| {
            if reserved.is_some()
                || count > self.pictures.remaining
                || !allows_pixels(&mut self.canvas.budget, count * 4)
            {
                return false;
            }
            if let Some(hold) = self.canvas.budget.hold(count * READER_BYTES_PER_PIXEL) {
                reserved = Some((count, hold));
                self.pictures.remaining -= count;
            }
            reserved.is_some()
        };
        let image = reader.picture_with_limit(link, max_pixels, &mut allows)?;
        let [width, height] = image.size;
        let count = width.checked_mul(height)?;
        if let Some((reserved, hold)) = reserved {
            if self.leaves_out_filters && reserved != count {
                return None;
            }
            drop(hold);
        } else if self.leaves_out_filters {
            return None;
        }
        if !allows_pixels(&mut self.canvas.budget, count) {
            return None;
        }
        let hold = self.canvas.budget.hold(count * 4)?;
        let row_bytes = width * 4;
        let bytes = if row_bytes == image.stride {
            image.bytes[..count * 4].to_vec()
        } else {
            let mut bytes = Vec::with_capacity(count * 4);
            for row in image.bytes.chunks_exact(image.stride).take(height) {
                bytes.extend_from_slice(&row[..row_bytes]);
            }
            bytes
        };
        Some(TexturePixels { size: image.size, bytes, _hold: hold })
    }

    fn read_vector_picture(&mut self, link: &[u8]) -> Option<TexturePixels> {
        if self.canvas.is_probe || link.len() > MOST_SVG_URI_BYTES {
            return None;
        }
        let _markup = self.canvas.budget.hold(4_096 + link.len() * 64)?;
        let bytes = crate::decode_data_uri(link)?;
        if !crate::is_acceptable(&bytes, true) {
            return None;
        }
        let picture = ColorPicture::read(bytes).ok()?;
        if picture.has_resources() {
            return None;
        }
        let size = picture.size?;
        let [width, height] = size.map(f64::from);
        let scale = (LONGEST_SVG_SIDE / width.max(height)).min(1.0);
        let dimensions = size.map(|side| (f64::from(side) * scale).ceil() as usize);
        let count = dimensions[0] * dimensions[1];
        if count > self.pictures.remaining {
            return None;
        }
        let canvas = self.canvas.open_tile(dimensions)?;
        let mut nested = Painter::new(&picture.tree, canvas);
        nested.paint_viewport(picture.frame.as_ref(), size, scale);
        let texture = self.canvas.finish_tile(nested.canvas, true)?;
        self.pictures.remaining -= count;
        Some(texture)
    }

    fn picture_base(&mut self, index: usize) -> Option<Rc<TexturePixels>> {
        if let Some(levels) = self.pictures.levels.get(&index) {
            return levels.first().cloned();
        }
        let Some(pixels) = self.read_picture(index) else {
            if self.leaves_out_filters {
                self.canvas.budget.leave_out();
            }
            return None;
        };
        let texture = Rc::new(pixels);
        self.pictures.levels.insert(index, vec![Rc::clone(&texture)]);
        Some(texture)
    }

    fn picture_rect(&mut self, index: usize, spot: &Spot) -> Option<Rect> {
        if !self.canvas.budget.allows(self.tree.elements()[index].cost as usize) {
            return None;
        }
        let units = Units { is_box: false, bounds: Rect::EMPTY, view: spot.view, font_size: spot.look.font_size };
        let value = |name, axis| units.length(self.tree.attribute(index, name)?, axis);
        let sides = [value(Name::Width, 0), value(Name::Height, 1)];
        let low = [value(Name::X, 0).unwrap_or_default(), value(Name::Y, 1).unwrap_or_default()];
        let size = if let [Some(width), Some(height)] = sides {
            [width, height]
        } else {
            let [width, height] = self.picture_base(index)?.size.map(|side| side as f64);
            match sides {
                [None, None] => [width, height],
                [Some(wide), None] => [wide, wide * height / width],
                [None, Some(high)] => [high * width / height, high],
                [Some(wide), Some(high)] => [wide, high],
            }
        };
        let high = [0, 1].map(|axis| low[axis] + size[axis]);
        let rect = Rect { low, high };
        (!rect.is_empty()).then_some(rect)
    }

    pub(super) fn picture_bounds(&mut self, index: usize, spot: &Spot) -> Option<Bounds> {
        if !self.pictures.has_pictures {
            return None;
        }
        if self.pictures.reader.is_none() {
            self.canvas.budget.leave_out();
            return None;
        }
        let box_rect = self.picture_rect(index, spot)?;
        let rect = Rect::around(box_rect.corners().map(|point| spot.matrix.point(point)));
        Some(Bounds {
            left: rect.low[0] as f32,
            top: rect.low[1] as f32,
            right: rect.high[0] as f32,
            bottom: rect.high[1] as f32,
        })
    }

    #[inline(never)]
    pub(super) fn paint_picture(&mut self, index: usize, spot: &Spot) {
        let Some(rect) = self.picture_rect(index, spot) else {
            return;
        };
        let Some(picture) = self.picture_base(index) else {
            return;
        };
        let own = picture.size.map(|side| side as f64);
        let frame = Frame { origin: [0.0; 2], size: own.map(|side| side as f32) };
        let aspect = self.tree.attribute(index, Name::PreserveAspectRatio).unwrap_or_default();
        let fit = frame.matrix(rect.size().map(|side| side as f32), aspect);
        let place = Affine::from(fit).followed_by(&Affine { origin: rect.low, ..Affine::IDENTITY });
        let first = place.point([0.0; 2]);
        let last = place.point(own);
        let low = [0, 1].map(|axis| rect.low[axis].max(first[axis]));
        let high = [0, 1].map(|axis| rect.high[axis].min(last[axis]));
        let box_rect = Rect { low, high };
        let place = place.followed_by(&spot.matrix);
        let length = |[x, y]: Point| (x * x + y * y).sqrt();
        let shrink = length(place.across).min(length(place.down));
        let Some(texture) = self.picture_level(index, shrink, spot.look.is_smooth, picture) else {
            if self.leaves_out_filters {
                self.canvas.budget.leave_out();
            }
            return;
        };
        let [x, y] = [0, 1].map(|axis| own[axis] / texture.size[axis] as f64);
        let scale = Affine { across: [x, 0.0], down: [0.0, y], origin: [0.0; 2] };
        let matrix = scale.followed_by(&place);
        let Some(ink) = Texture::new(texture, matrix, spot.opacity, false, spot.look.is_smooth) else {
            return;
        };
        self.paint_texture(box_rect.corners().map(|point| spot.matrix.point(point)), &Shade::Texture(ink), spot);
        if self.leaves_out_filters && self.canvas.budget.is_full() {
            self.canvas.budget.leave_out();
        }
    }

    fn picture_level(
        &mut self,
        index: usize,
        mut shrink: f64,
        smooth: bool,
        mut picture: Rc<TexturePixels>,
    ) -> Option<Rc<TexturePixels>> {
        if !smooth {
            return Some(picture);
        }
        let levels = self.pictures.levels.get_mut(&index)?;
        let mut level = 0;
        while shrink > 0.0 && shrink <= 0.5 && picture.size.iter().any(|&side| side > 1) {
            level += 1;
            shrink *= 2.0;
            if level == levels.len() {
                levels.push(Rc::new(picture.half(&mut self.canvas.budget)?));
            }
            picture = Rc::clone(&levels[level]);
        }
        Some(picture)
    }
}
