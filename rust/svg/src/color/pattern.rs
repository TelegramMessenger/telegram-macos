use super::affine::Affine;
use super::frame::Frame;
use super::look::origin;
use super::marker::Source;
use super::painter::{DEPTH, Painter, Spot};
use super::region::{Rect, Units};
use super::shade::Shade;
use super::texture::Texture;
use super::words::{Kind, Name};
use crate::matrix::Matrix;
use path_raster::Point;

const MOST_PIXELS: f64 = 4_194_304.0;
const MOST_SIDE: f64 = 8192.0;

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
pub(super) struct TileKey {
    pub owner: usize,
    pub size: [usize; 2],
    coordinates: [u32; 6],
}

impl<'a> Painter<'a> {
    pub(super) fn pattern(&mut self, source: &Source<'a, '_>, user: &Spot<'a>, opacity: f32) -> Option<Shade> {
        let server = source.paint.server?;
        let spot = source.spot;
        let tree = self.tree;
        if !self.canvas.budget.allows(server.length / 4) {
            return None;
        }
        let kind = |index: usize| tree.elements()[index].kind;
        let target = server.target.filter(|&index| kind(index) == Kind::Pattern)?;
        let mut chain = vec![target];
        while chain.len() < DEPTH
            && let Some(next) = tree.link(*chain.last()?)
            && kind(next) == Kind::Pattern
            && !chain.contains(&next)
        {
            chain.push(next);
        }
        if !self.canvas.budget.allows(
            chain.iter().map(|&index| tree.elements()[index].cost as usize * 4 + tree.children(index).count()).sum(),
        ) {
            return None;
        }
        let value = |name| chain.iter().find_map(|&index| tree.attribute(index, name));
        let owner = chain.iter().copied().find(|&index| tree.children(index).any(|child| kind(child).is_drawn()));
        let owner = owner.filter(|&index| !self.path_contains(user, index))?;
        let is = |name, word: &[u8]| value(name).is_some_and(|value| value.eq_ignore_ascii_case(word));
        let is_box = !is(Name::PatternUnits, b"userSpaceOnUse");
        let bounds = source.bounds(self).map_or(Rect::EMPTY, Rect::from);
        let units = Units { is_box, bounds, view: spot.view, font_size: spot.look.font_size };
        let zero = if is_box { bounds.low } else { [0.0; 2] };
        let tile = units.rect(Rect { low: zero, high: zero }, value);
        if tile.is_empty() {
            return None;
        }
        let origin = value(Name::TransformOrigin).and_then(|text| origin(text, spot.look.font_size, spot.view));
        let parse = |text| {
            let matrix = Matrix::of_a_paint(text, spot.look.font_size, spot.view);
            Affine::from(matrix.around(origin.unwrap_or_default()))
        };
        let transform = value(Name::PatternTransform).map_or(Affine::IDENTITY, parse);
        let matrix = transform.followed_by(&spot.matrix);
        let length = |[x, y]: Point| (x * x + y * y).sqrt();
        let size = tile.size();
        let pixels = [size[0] * length(matrix.across), size[1] * length(matrix.down)];
        let [width, height] = pixels;
        if !(width > 0.0 && height > 0.0 && width.is_finite() && height.is_finite()) {
            return None;
        }
        let fit = 1.0_f64.min((MOST_PIXELS / width / height).sqrt()).min(MOST_SIDE / width).min(MOST_SIDE / height);
        let size_in_pixels = pixels.map(|value| (value * fit - 0.001).ceil().max(1.0) as usize);
        let step = [0, 1].map(|axis| size[axis] / size_in_pixels[axis] as f64);
        let scaled = |[x, y]: Point, origin| Affine { across: [x, 0.0], down: [0.0, y], origin };
        let frame = value(Name::ViewBox).and_then(Frame::parse);
        let content_is_box = is(Name::PatternContentUnits, b"objectBoundingBox");
        let (content, view) = if let Some(frame) = frame {
            (
                Affine::from(
                    frame.matrix(size.map(|side| side as f32), value(Name::PreserveAspectRatio).unwrap_or_default()),
                ),
                frame.size,
            )
        } else {
            (scaled(if content_is_box { bounds.size() } else { [1.0; 2] }, [0.0; 2]), spot.view)
        };
        let content = content.followed_by(&scaled(step.map(|side| 1.0 / side), [0.0; 2]));
        let coordinates = [
            content.across[0] as f32,
            content.down[1] as f32,
            content.origin[0] as f32,
            content.origin[1] as f32,
            view[0],
            view[1],
        ]
        .map(|value| if value == 0.0 { 0 } else { value.to_bits() });
        let key = TileKey { owner, size: size_in_pixels, coordinates };
        let pixels = self.tile_pixels(key, content, view, user)?;
        Texture::new(pixels, scaled(step, tile.low).followed_by(&matrix), opacity, true, true).map(Shade::Texture)
    }
}
