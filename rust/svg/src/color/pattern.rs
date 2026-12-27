use super::affine::Affine;
use super::budget::Hold;
use super::frame::Frame;
use super::marker::Source;
use super::painter::{DEPTH, Painter, Spot};
use super::pixels::{Color, share};
use super::region::{Rect, Units};
use super::shade::Shade;
use super::words::{Kind, Name};
use crate::matrix::Matrix;
use path_raster::Point;
use std::ops::Range;
use std::rc::Rc;

const MOST_PIXELS: f64 = 4_194_304.0;
const MOST_SIDE: f64 = 8192.0;

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
pub(super) struct TileKey {
    pub owner: usize,
    pub size: [usize; 2],
    coordinates: [u32; 6],
}

pub(super) struct TilePixels {
    pub size: [usize; 2],
    pub bytes: Vec<u8>,
    pub _hold: Hold,
}

fn wrap(value: i64, side: usize) -> usize {
    if value >= 0 && value < side as i64 { value as usize } else { value.rem_euclid(side as i64) as usize }
}

fn next(index: usize, side: usize) -> usize {
    if index + 1 == side { 0 } else { index + 1 }
}

pub(super) struct Pattern {
    pixels: Rc<TilePixels>,
    origin: Point,
    across: Point,
    down: Point,
    opacity: f32,
    smooth: bool,
}

impl Pattern {
    fn new(pixels: Rc<TilePixels>, matrix: Affine, opacity: f32) -> Option<Self> {
        let Affine { across, down, origin } = matrix.inverse()?;
        let start = [0, 1].map(|axis| origin[axis] + (across[axis] + down[axis]) / 2.0);
        let smooth =
            across != [1.0, 0.0] || down != [0.0, 1.0] || start.iter().any(|&value| value != value.floor() + 0.5);
        let origin = if smooth { start.map(|value| value - 0.5) } else { start };
        Some(Self { pixels, origin, across, down, opacity, smooth })
    }

    pub fn cost(&self) -> usize {
        if self.smooth { 12 } else { 4 }
    }

    fn line(&self, row: usize) -> &[[u8; 4]] {
        let width = self.pixels.size[0];
        self.pixels.bytes[row * width * 4..][..width * 4].as_chunks().0
    }

    pub fn colors(&self, columns: Range<usize>, row: usize, colors: &mut Vec<Color>) {
        let [width, height] = self.pixels.size;
        let place = |axis: usize, column: usize| {
            self.origin[axis] + self.across[axis] * column as f64 + self.down[axis] * row as f64
        };
        let y = place(1, columns.start);
        if self.across[1] != 0.0 || y.is_nan() || y.abs() >= 1e15 {
            colors.extend(columns.map(|column| self.color(column, row)));
            return;
        }
        let top = y.floor();
        let fy = (y - top) as f32;
        let first = wrap(top as i64, height);
        let (upper, lower) = (self.line(first), self.line(next(first, height)));
        let mut cell = None;
        let mut corners = [[0.0; 4]; 4];
        colors.extend(columns.map(|column| {
            let x = place(0, column);
            if x.is_nan() || x.abs() >= 1e15 {
                return [0.0; 4];
            }
            let left = x.floor();
            if cell != Some(left as i64) {
                cell = Some(left as i64);
                let first = wrap(left as i64, width);
                let second = next(first, width);
                corners = [upper[first], upper[second], lower[first], lower[second]].map(|pixel| pixel.map(share));
            }
            let [upper_left, upper_right, lower_left, lower_right] = corners;
            if !self.smooth {
                return upper_left.map(|value| value * self.opacity);
            }
            let fx = (x - left) as f32;
            [0, 1, 2, 3].map(|lane| {
                let upper = upper_left[lane] * (1.0 - fx) + upper_right[lane] * fx;
                let lower = lower_left[lane] * (1.0 - fx) + lower_right[lane] * fx;
                (upper * (1.0 - fy) + lower * fy) * self.opacity
            })
        }));
    }

    pub fn color(&self, column: usize, row: usize) -> Color {
        let point =
            [0, 1].map(|axis| self.origin[axis] + self.across[axis] * column as f64 + self.down[axis] * row as f64);
        if !point.iter().all(|value| value.abs() < 1e15) {
            return [0.0; 4];
        }
        let [left, top] = point.map(f64::floor);
        let [width, height] = self.pixels.size;
        let (x, y) = (wrap(left as i64, width), wrap(top as i64, height));
        let upper = self.line(y);
        let upper_left = upper[x].map(share);
        if !self.smooth {
            return upper_left.map(|value| value * self.opacity);
        }
        let (fx, fy) = ((point[0] - left) as f32, (point[1] - top) as f32);
        let (right, lower) = (next(x, width), self.line(next(y, height)));
        let (upper_right, lower_left, lower_right) =
            (upper[right].map(share), lower[x].map(share), lower[right].map(share));
        [0, 1, 2, 3].map(|lane| {
            let upper = upper_left[lane] * (1.0 - fx) + upper_right[lane] * fx;
            let lower = lower_left[lane] * (1.0 - fx) + lower_right[lane] * fx;
            (upper * (1.0 - fy) + lower * fy) * self.opacity
        })
    }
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
        let transform = value(Name::PatternTransform).map_or(Affine::IDENTITY, |text| Matrix::parse(text).into());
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
        Pattern::new(pixels, scaled(step, tile.low).followed_by(&matrix), opacity).map(Shade::Pattern)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::color::budget::{Budget, Limits};

    #[test]
    fn a_row_has_the_colours_of_its_pixels() {
        let size = [7, 5];
        let bytes: Vec<u8> = (0..size[0] * size[1] * 4).map(|index| (index * 73 % 251) as u8).collect();
        let _hold = Budget::new(Limits::PICTURE).hold(bytes.len()).unwrap();
        let pixels = Rc::new(TilePixels { size, bytes, _hold });
        let matrices = [
            ([1.0, 0.0], [0.0, 1.0], [0.0, 0.0]),
            ([0.37, 0.0], [0.0, 2.3], [-41.7, 3.2]),
            ([-1.9, 0.0], [0.4, 0.8], [12.5, -9.0]),
            ([0.7, 0.7], [-0.7, 0.7], [0.0, 0.0]),
            ([3e13, 0.0], [0.0, 1.0], [0.0, 2e15]),
        ];
        for (across, down, origin) in matrices {
            let pattern = Pattern::new(pixels.clone(), Affine { across, down, origin }, 0.6).unwrap();
            for row in 0..20 {
                let mut colors = Vec::new();
                pattern.colors(3..90, row, &mut colors);
                let expected: Vec<Color> = (3..90).map(|column| pattern.color(column, row)).collect();
                assert_eq!(colors, expected);
            }
        }
    }
}
