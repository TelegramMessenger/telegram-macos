use std::iter::successors;

use crate::{Background, COLOR_STOPS, Ellipse, Glyph, Gradient, Pattern, Rect};

const TINT_WIDTH: f64 = 380.0;
const TINT_ALPHA: f64 = 0.6;
const GLYPH_ALPHA: f64 = 0.8;
const ROWS: usize = 5;
const GLYPHS_PER_ROW: usize = 6;
const DIRECTIONS: [[f64; 2]; 2 * GLYPHS_PER_ROW] = [
    [6.123233995736766e-17, -1.0],
    [0.8660254037844386, -0.5],
    [0.8660254037844387, 0.49999999999999983],
    [6.123233995736766e-17, 1.0],
    [-0.8660254037844385, 0.5000000000000003],
    [-0.866025403784439, -0.4999999999999994],
    [0.4999999999999999, -0.8660254037844387],
    [1.0, -1.1102230246251565e-16],
    [0.5000000000000003, 0.8660254037844385],
    [-0.49999999999999983, 0.8660254037844387],
    [-1.0, 5.66553889764798e-16],
    [-0.5000000000000004, -0.8660254037844384],
];
const RANDOM_STEP: u32 = 1_099_087_573;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Style {
    Item { gift_center_y: f64, corner_radius: f64 },
    Message { pattern_center_y: f64, corner_radius: f64 },
    Header { pattern_center_y: f64 },
    Profile { avatar_center: [f64; 2], avatar_size: f64, default_height: f64, gradient_center: [f64; 2] },
}

#[derive(Clone, Debug, PartialEq)]
pub struct Backdrop<'a> {
    pub style: Style,
    pub width: f64,
    pub height: f64,
    pub scale: f64,
    pub fill: Option<[f64; 3]>,
    pub gradient: Option<[[f64; 3]; COLOR_STOPS]>,
    pub pattern: Option<([f64; 3], Glyph<'a>)>,
}

struct Layout {
    gradient: Rect,
    gradient_center: [f64; 2],
    corner_radius: f64,
    pattern_center: [f64; 2],
    tint_height: f64,
    first_row: f64,
    row_distance: f64,
    glyph_size: f64,
}

fn mix(value: u32) -> u32 {
    let step = |left: u32, right: u32, last: u32, mask: u32| (value & mask) << last ^ (value << left ^ value) >> right;
    step(13, 19, 12, 429_496_729)
        ^ step(2, 25, 4, 4_294_967_288)
        ^ step(3, 11, 17, 429_496_280)
        ^ value.wrapping_mul(1_664_525).wrapping_add(1_013_904_223)
}

fn randoms() -> impl Iterator<Item = f32> {
    let unit = |mixed: u32| mixed as f32 * 2.328_306_4e-10;
    let first = unit(mix(mix(mix(123_u32.wrapping_mul(RANDOM_STEP)))));
    successors(Some(first), move |last| Some(unit(mix((last * RANDOM_STEP as f32) as u32))))
}

fn overlap(start: f64, length: f64, limit: f64) -> Option<(f64, f64)> {
    let first = if start <= 0.0 { 0.0 } else { start };
    let end = start + length;
    let visible = if limit < end { limit } else { end } - first;
    (visible > 0.0).then_some((first, visible))
}

impl Backdrop<'_> {
    fn layout(&self) -> Layout {
        let (width, height) = (self.width, self.height);
        let (pattern_center, default_height, avatar_size, corner_radius) = match self.style {
            Style::Item { gift_center_y: y, corner_radius } | Style::Message { pattern_center_y: y, corner_radius } => {
                ([width / 2.0, y], height, 100.0, corner_radius)
            }
            Style::Header { pattern_center_y } => ([width / 2.0, pattern_center_y], 300.0, 100.0, 0.0),
            Style::Profile { avatar_center, avatar_size, default_height, .. } => (avatar_center, default_height, avatar_size, 0.0),
        };
        let (gradient_width, gradient_center) = match self.style {
            Style::Profile { gradient_center, .. } => (width, gradient_center),
            _ => (default_height, [0.5, pattern_center[1] / default_height]),
        };
        let top = if matches!(self.style, Style::Header { .. }) { 0.0 } else { height - default_height };
        let [distance, row_distance, glyph_size] = if width <= 60.0 {
            [0.35, 0.3, 0.4]
        } else if width < 150.0 || matches!(self.style, Style::Item { .. }) {
            [0.6, 0.6, 0.83]
        } else {
            [1.0; 3]
        };
        Layout {
            gradient: Rect { x: (width - gradient_width) / 2.0, y: top, width: gradient_width, height: default_height },
            gradient_center,
            corner_radius: if corner_radius > 0.0 { corner_radius.min(width.min(height) / 2.0).max(0.0) } else { 0.0 },
            pattern_center,
            tint_height: default_height.floor(),
            first_row: (avatar_size / 2.0 + 22.0) * distance,
            row_distance: 28.0 * row_distance,
            glyph_size: 26.0 * glyph_size,
        }
    }

    fn visible(&self, frame: &Rect) -> Option<Rect> {
        let (x, width) = overlap(frame.x, frame.width, self.width)?;
        let (y, height) = overlap(frame.y, frame.height, self.height)?;
        Some(Rect { x, y, width, height })
    }

    fn frames(&self, layout: &Layout) -> Vec<Rect> {
        (0..ROWS * GLYPHS_PER_ROW)
            .zip(randoms())
            .map(|(index, random)| {
                let (row, column) = (index / GLYPHS_PER_ROW, index % GLYPHS_PER_ROW);
                let distance = layout.first_row + row as f64 * layout.row_distance;
                let [right, down] = DIRECTIONS[row % 2 * GLYPHS_PER_ROW + column];
                let size = (layout.glyph_size * (0.7 + f64::from(random) * (1.0 - 0.7))).floor();
                let [x, y] = layout.pattern_center;
                Rect { x: x + right * distance - size / 2.0, y: y + down * distance - size / 2.0, width: size, height: size }
            })
            .filter(|frame| self.visible(frame).is_some())
            .collect()
    }

    pub fn render_into(&self, bgra: &mut [u8]) -> Option<(usize, usize, usize)> {
        let layout = self.layout();
        let (frame, [x, y]) = (layout.gradient, layout.gradient_center);
        let ellipse = Ellipse {
            center: [frame.x + x * frame.width, frame.y + y * frame.height],
            radii: [(1.0 - x).abs() * frame.width, (1.0 - y).abs() * frame.height],
        };
        let gradient = self.gradient.filter(|_| ellipse.radii.iter().all(|radius| *radius > 0.0));
        let gradient = gradient.and_then(|colors| Some(Gradient { ellipse, clip: self.visible(&frame)?, colors }));
        let [x, y] = layout.pattern_center;
        let tint = Rect { x: x - TINT_WIDTH / 2.0, y: y - layout.tint_height / 2.0, width: TINT_WIDTH, height: layout.tint_height };
        let pattern = self.pattern.and_then(|pattern| Some((pattern, self.visible(&tint)?, self.frames(&layout))));
        Background {
            width: self.width,
            height: self.height,
            scale: self.scale,
            corner_radius: layout.corner_radius,
            fill: self.fill,
            gradient,
            pattern: pattern.as_ref().map(|((color, glyph), clip, frames)| Pattern {
                ellipse: Ellipse { center: layout.pattern_center, radii: [TINT_WIDTH / 2.0, layout.tint_height / 2.0] },
                clip: *clip,
                color: *color,
                color_alpha: TINT_ALPHA,
                glyph: *glyph,
                glyph_alpha: GLYPH_ALPHA,
                frames,
            }),
        }
        .render_into(bgra)
    }
}
