use std::borrow::Cow;
use std::mem::take;
use std::sync::Arc;

use telegram_picture_filters::{
    AdjustmentFilter, ColorCube, Curve, Enhancement, Gaussian, HighlightsAndShadows, PictureAdjustments, Rect,
    ReductionAxis, VignetteAndGrain, WhiteBalance, srgb_decode, srgb_encode,
};

use crate::geometry::{Transform, clipped, combined, is_empty, is_unbounded, least, most, unbounded};
use crate::render::{Renderer, Setup};
use crate::shape::{Fraction, RoundedRect};
use crate::source::{Batch, Blend, Blurred, Channels, Filter, Reduced, Rows, Source, Tint, levels};
use crate::space::{Color, ColorSpace, Image, Space, threads};

pub const MOST_NODES: usize = 128;
pub const LONGEST_SIDE: f64 = 16_384.0;
pub const MOST_PIXELS: f64 = 16_777_216.0;
const ROW_BYTES: usize = 8192;

pub enum Effect<'a> {
    ColorControls { brightness: f64, contrast: f64, saturation: f64 },
    Temperature { neutral: f64, target: f64 },
    HighlightShadow { highlights: f64, shadows: f64 },
    Polynomial([f64; 4]),
    EncodeSrgb,
    DecodeSrgb,
    ColorCube { data: Cow<'a, [u8]>, dimension: usize },
    ToneCurve(Vec<f64>),
    VignetteAndGrain { vignette: f64, grain: f64 },
    Adjustments(PictureAdjustments),
    Blur { sigma: f64 },
    Dissolve { target: Picture<'a>, amount: f64 },
    Maximum(Picture<'a>),
    Masked { mask: Picture<'a>, background: Picture<'a>, by_alpha: bool },
}

#[derive(Clone)]
pub struct Picture<'a>(Arc<Node<'a>>);

struct Node<'a> {
    extent: Rect,
    cost: usize,
    curves: Option<Curves<'a>>,
    encoded: Option<Picture<'a>>,
    step: Step<'a>,
}

#[derive(Clone)]
struct Curves<'a> {
    image: Arc<Image<'a>>,
    in_srgb: bool,
    channels: Vec<Channels>,
}

enum Step<'a> {
    Missing,
    Image(Arc<Image<'a>>),
    Color(Color),
    Gradient([Color; 2], Fraction),
    RoundedRect { radius: f64, color: Color },
    Moved { source: Picture<'a>, by: Transform, back: Transform },
    Resized { source: Picture<'a>, scale: (f64, f64) },
    Cropped(Picture<'a>),
    Mixed([Picture<'a>; 2], Blend),
    Masked { pictures: [Picture<'a>; 3], by_alpha: bool },
    Tinted { source: Picture<'a>, tint: Tint, in_srgb: bool },
    Cube { source: Picture<'a>, data: Cow<'a, [u8]>, dimension: usize },
    VignetteAndGrain { source: Picture<'a>, vignette: f64, grain: f64 },
    Adjusted { source: Picture<'a>, values: PictureAdjustments },
    Blurred { source: Picture<'a>, sigma: f64 },
}

pub struct Enhancer(Arc<Enhancement>);

impl Enhancer {
    pub fn enhance<'a>(&self, picture: &Picture<'a>) -> Picture<'a> {
        picture.tinted(Tint::Enhancement(self.0.clone()), false)
    }
}

impl<'a> Picture<'a> {
    fn new(extent: Rect, cost: usize, step: Step<'a>) -> Self {
        Self::with(extent, cost, None, None, step)
    }

    fn with(
        extent: Rect,
        cost: usize,
        curves: Option<Curves<'a>>,
        encoded: Option<Picture<'a>>,
        step: Step<'a>,
    ) -> Self {
        if cost > MOST_NODES {
            return Self(Arc::new(Node {
                extent,
                cost: MOST_NODES + 1,
                curves: None,
                encoded: None,
                step: Step::Missing,
            }));
        }
        Self(Arc::new(Node { extent, cost, curves, encoded, step }))
    }

    fn unavailable(extent: Rect) -> Self {
        Self::new(extent, 1, Step::Missing)
    }

    pub fn image(image: Image<'a>) -> Self {
        let image = Arc::new(image);
        let extent = Rect::new(0.0, 0.0, image.width as f64, image.height as f64);
        let curves = Curves { image: image.clone(), in_srgb: false, channels: Vec::new() };
        Self::with(extent, 1, Some(curves), None, Step::Image(image))
    }

    pub fn color(color: Color) -> Self {
        Self::new(unbounded(), 1, Step::Color(color))
    }

    fn gradient(colors: [Color; 2], fraction: Option<Fraction>) -> Self {
        Self::new(unbounded(), 1, fraction.map_or(Step::Missing, |fraction| Step::Gradient(colors, fraction)))
    }

    pub fn linear_gradient(colors: [Color; 2], start: (f64, f64), end: (f64, f64)) -> Self {
        Self::gradient(colors, Fraction::linear(start, end))
    }

    pub fn radial_gradient(colors: [Color; 2], center: (f64, f64), radii: (f64, f64)) -> Self {
        Self::gradient(colors, Fraction::radial(center, radii))
    }

    pub fn rounded_rect(area: Rect, radius: f64, color: Color) -> Self {
        Self::new(area, 1, Step::RoundedRect { radius, color })
    }

    fn unframed(&self) -> &Self {
        let mut picture = self;
        loop {
            picture = match &picture.0.step {
                Step::Cropped(source) if source.extent() == picture.extent() => source,
                Step::Moved { source, by, back }
                    if by.is_shift()
                        && back.x.fract() == 0.0
                        && back.y.fract() == 0.0
                        && source.extent().width == picture.extent().width
                        && source.extent().height == picture.extent().height =>
                {
                    source
                }
                _ => return picture,
            };
        }
    }

    fn copy_pixels(&self, output: ColorSpace, pixels: &mut [u8]) -> bool {
        let Step::Image(image) = &self.unframed().0.step else { return false };
        if image.space != output || image.pixels.len() != pixels.len() {
            return false;
        }
        for (target, source) in pixels.chunks_mut(ROW_BYTES).zip(image.pixels.chunks(ROW_BYTES)) {
            target.copy_from_slice(source);
            let target = target.as_chunks_mut::<4>().0;
            if target.iter().fold(u32::MAX, |all, &pixel| all & u32::from_le_bytes(pixel)) >> 24 != 255 {
                for [r, g, b, a] in target {
                    [*r, *g, *b] = [*r, *g, *b].map(|part| part.min(*a));
                }
            }
        }
        true
    }

    pub(crate) fn untouched(&self, mut area: Rect) -> Option<(&Image<'a>, Rect)> {
        let mut picture = self;
        let image = loop {
            picture = match &picture.0.step {
                Step::Mixed([front, _], Blend::Over) => front,
                Step::Cropped(source) if clipped(picture.extent(), area) == area => source,
                Step::Moved { source, by, .. }
                    if by.is_shift() && [by.x, by.y].iter().all(|v| v.fract() == 0.0 && v.abs() < 1e9) =>
                {
                    area.x -= by.x;
                    area.y -= by.y;
                    source
                }
                Step::Image(image) if clipped(picture.extent(), area) == area => break image,
                _ => return None,
            };
        };
        Some((image, area))
    }

    pub(crate) fn copy_untouched(&self, area: Rect, output: ColorSpace, pixels: &mut [u8]) -> bool {
        let Some((image, area)) = self.untouched(area) else { return false };
        let (rgba, rest) = image.pixels.as_chunks::<4>();
        if image.space != output
            || !rest.is_empty()
            || image.width.checked_mul(image.height) != Some(rgba.len())
            || rgba.iter().fold(u32::MAX, |all, &pixel| all & u32::from_le_bytes(pixel)) >> 24 != 255
        {
            return false;
        }
        let stride = image.width * 4;
        let start = (image.height - area.max_y() as usize) * stride + area.x as usize * 4;
        for (row, source) in pixels.chunks_exact_mut(area.width as usize * 4).zip(image.pixels[start..].chunks(stride))
        {
            row.copy_from_slice(&source[..row.len()]);
        }
        true
    }

    pub fn with_frame(&self, bytes: &[u8]) -> Option<Self> {
        Some(match &self.0.step {
            Step::Image(image) if image.pixels.is_empty() => {
                let (width, height) = (image.width, image.height);
                if width.checked_mul(height)?.checked_mul(4)? != bytes.len() {
                    return None;
                }
                Self::image(Image { width, height, space: image.space, pixels: bytes.to_vec().into() })
            }
            Step::Moved { source, by, .. } => source.with_frame(bytes)?.transformed(*by),
            Step::Cropped(source) => source.with_frame(bytes)?.cropped(self.extent()),
            Step::Mixed([front, base], Blend::Over) => front.with_frame(bytes)?.composited(base),
            _ => return None,
        })
    }

    pub(crate) fn draw_whole(&self, area: Rect, output: ColorSpace, pixels: &mut [u8]) -> bool {
        if let Step::Mixed([front, base], Blend::Over) = &self.0.step
            && let Step::Color(color) = base.0.step
        {
            return Space { output, linear: false }.color(color).is_some()
                && front.draw_whole(area, output, pixels)
                && pixels.as_chunks::<4>().0.iter().all(|pixel| pixel[3] == 255);
        }
        if area != self.extent() {
            return false;
        }
        let picture = self.unframed();
        let Step::Adjusted { source, values } = &picture.0.step else { return picture.copy_pixels(output, pixels) };
        let (width, height) = (area.width as usize, area.height as usize);
        AdjustmentFilter::new(picture.extent(), *values).is_some_and(|filter| {
            source.copy_pixels(output, pixels) && filter.apply_rgba(pixels, width, height, width * 4)
        })
    }

    pub fn extent(&self) -> Rect {
        self.0.extent
    }

    pub(crate) fn cost(&self) -> usize {
        self.0.cost
    }

    pub(crate) fn encoded(&self) -> Option<&Self> {
        self.0.encoded.as_ref()
    }

    pub fn transformed(&self, by: Transform) -> Self {
        let Some(back) = by.inverted().filter(Transform::is_finite) else {
            return Self::unavailable(Rect::MISSING);
        };
        let extent = self.extent();
        let is_whole = is_unbounded(extent) || extent.is_missing();
        let extent = if is_whole { extent } else { by.bounds(extent) };
        let encoded = self.encoded().filter(|_| by.is_shift()).map(|encoded| encoded.transformed(by));
        Self::with(extent, self.cost() + 1, None, encoded, Step::Moved { source: self.clone(), by, back })
    }

    pub fn resized(&self, width: f64, height: f64) -> Self {
        let extent = self.extent();
        if width == extent.width && height == extent.height {
            return self.clone();
        }
        let bounds = Rect::new(0.0, 0.0, width, height);
        let fits = width.is_finite() && height.is_finite() && width > 0.0 && height > 0.0;
        if !fits || extent.width == 0.0 || extent.height == 0.0 || is_unbounded(extent) {
            return Self::unavailable(bounds);
        }
        let area = extent.normalized();
        let scale = (area.width / width, area.height / height);
        Self::new(bounds, self.cost() + 1, Step::Resized { source: self.clone(), scale })
    }

    pub fn cropped(&self, to: Rect) -> Self {
        let encoded = self.encoded().map(|encoded| encoded.cropped(to));
        let extent = clipped(self.extent(), to);
        Self::with(extent, self.cost() + 1, None, encoded, Step::Cropped(self.clone()))
    }

    fn mixed(&self, base: &Self, blend: Blend) -> Self {
        let step = Step::Mixed([self.clone(), base.clone()], blend);
        Self::new(combined(self.extent(), base.extent()), self.cost() + base.cost() + 1, step)
    }

    pub fn composited(&self, over: &Self) -> Self {
        self.mixed(over, Blend::Over)
    }

    fn tinted(&self, tint: Tint, in_srgb: bool) -> Self {
        Self::new(self.extent(), self.cost() + 1, Step::Tinted { source: self.clone(), tint, in_srgb })
    }

    fn channels(&self, channels: Channels, in_srgb: bool, encoded: Option<Self>) -> Self {
        let curves = self.0.curves.clone().map(|mut curves| {
            curves.in_srgb |= in_srgb;
            curves.channels.push(channels.clone());
            curves
        });
        let step = Step::Tinted { source: self.clone(), tint: Tint::Channels(channels), in_srgb };
        Self::with(self.extent(), self.cost() + 1, curves, encoded, step)
    }

    fn step(&self, step: impl FnOnce(Self) -> Step<'a>) -> Self {
        Self::new(self.extent(), self.cost() + 1, step(self.clone()))
    }

    pub fn applying(&self, effect: Effect<'a>) -> Self {
        let extent = self.extent();
        match effect {
            Effect::Blur { sigma } => self.blurred(sigma),
            Effect::EncodeSrgb => self.channels(Channels::Encode, false, None),
            Effect::DecodeSrgb => self.channels(Channels::Decode, false, Some(self.clone())),
            Effect::VignetteAndGrain { vignette, grain } => {
                if !vignette.is_finite() || !grain.is_finite() {
                    return Self::unavailable(extent);
                }
                if vignette == 0.0 && grain <= 0.0 {
                    return self.clone();
                }
                self.step(|source| Step::VignetteAndGrain { source, vignette, grain })
            }
            Effect::Temperature { neutral, target } => match WhiteBalance::new(neutral, target) {
                None => Self::unavailable(extent),
                Some(_) if neutral == target => self.clone(),
                Some(balance) => self.tinted(Tint::Balance(balance), true),
            },
            Effect::HighlightShadow { highlights, shadows } => {
                if !highlights.is_finite() || !shadows.is_finite() {
                    return Self::unavailable(extent);
                }
                let light = least(1.0, most(0.0, highlights)) as f32;
                let shade = least(1.0, most(-1.0, shadows)) as f32;
                if light == 1.0 && shade == 0.0 {
                    return self.clone();
                }
                HighlightsAndShadows::new(highlights, shadows).map_or_else(
                    || Self::unavailable(extent),
                    |filter| self.tinted(Tint::HighlightsAndShadows(Arc::new(filter)), true),
                )
            }
            Effect::ToneCurve(values) => {
                const PLAIN: [f32; 5] = [0.0, 0.25, 0.5, 0.75, 1.0];
                let mut points = PLAIN;
                for (point, value) in points.iter_mut().zip(values) {
                    if !(0.0..=1.0).contains(&value) {
                        return Self::unavailable(extent);
                    }
                    *point = value as f32;
                }
                if points == PLAIN {
                    return self.clone();
                }
                let [a, b, c, d, e] = points;
                self.channels(Channels::Tones(Curve::new(a, b, c, d, e)), true, None)
            }
            Effect::Adjustments(values) => {
                if values.is_neutral() {
                    return self.clone();
                }
                self.step(|source| Step::Adjusted { source, values })
            }
            Effect::Polynomial(parts) => {
                let parts = parts.map(|part| part as f32);
                if !parts.iter().all(|part| part.is_finite()) {
                    return Self::unavailable(extent);
                }
                self.channels(Channels::Polynomial(parts), false, None)
            }
            Effect::ColorControls { brightness, contrast, saturation } => {
                let (lift, gain, amount) = (brightness as f32, contrast as f32, saturation as f32);
                if !lift.is_finite() || !gain.is_finite() || !amount.is_finite() {
                    return Self::unavailable(extent);
                }
                if lift == 0.0 && gain == 1.0 && amount == 1.0 {
                    return self.clone();
                }
                self.tinted(Tint::Controls { lift, gain, amount }, false)
            }
            Effect::ColorCube { data, dimension } => self.step(|source| Step::Cube { source, data, dimension }),
            Effect::Dissolve { target, amount } => {
                if !amount.is_finite() {
                    return Self::unavailable(extent);
                }
                self.mixed(&target, Blend::Dissolve(least(1.0, most(0.0, amount)) as f32))
            }
            Effect::Maximum(other) => self.mixed(&other, Blend::Maximum),
            Effect::Masked { mask, background, by_alpha } => {
                let extent = combined(extent, background.extent());
                let cost = self.cost() + background.cost() + mask.cost() + 1;
                Self::new(extent, cost, Step::Masked { pictures: [self.clone(), background, mask], by_alpha })
            }
        }
    }

    fn blurred(&self, sigma: f64) -> Self {
        if sigma == 0.0 {
            return self.clone();
        }
        let extent = self.extent();
        let area = extent.normalized();
        let is_finite = [area.x, area.max_x(), area.y, area.max_y()].iter().all(|side| side.is_finite());
        let (width, height) = (area.width.ceil(), area.height.ceil());
        if is_empty(area) || is_unbounded(area) || !is_finite || !is_small(width, height) {
            return Self::unavailable(extent);
        }
        self.step(|source| Step::Blurred { source, sigma })
    }

    pub fn enhancer(&self) -> Option<Enhancer> {
        const SIDE: f64 = Enhancement::SAMPLE_SIDE as f64;
        let extent = self.extent();
        let (width, height) = (extent.width, extent.height);
        let is_finite = width.is_finite() && height.is_finite();
        if is_unbounded(extent) || !is_finite || !(width > 0.0 && height > 0.0) {
            return None;
        }
        let scale = least(1.0, SIDE / most(width, height));
        let sample = self.resized(most(1.0, (width * scale).round()), most(1.0, (height * scale).round()));
        let rendered;
        let image = match &sample.unframed().0.step {
            Step::Image(image) if image.space == ColorSpace::Srgb => image.as_ref(),
            _ => {
                rendered = Renderer { output: ColorSpace::Srgb, linear: false }.image(&sample, sample.extent())?;
                &rendered
            }
        };
        let correction = Enhancement::new(&image.pixels, image.width, image.height, srgb_encode, srgb_decode)?;
        Some(Enhancer(Arc::new(correction)))
    }

    #[inline(never)]
    fn prepare_leaf<'p>(&'p self, setup: &mut Setup) -> Option<Source<'p>> {
        let space = setup.space;
        Some(match &self.0.step {
            Step::Image(image) => Source::Bitmap(setup.bitmap(image)?),
            Step::Color(color) => Source::Color(space.color(*color)?),
            Step::Gradient([a, b], fraction) => Source::Gradient([space.color(*a)?, space.color(*b)?], *fraction),
            Step::RoundedRect { radius, color } => {
                Source::RoundedRect(RoundedRect::new(self.extent(), *radius, space.color(*color)?)?)
            }
            _ => return None,
        })
    }

    pub(crate) fn prepare<'p>(&'p self, setup: &mut Setup) -> Option<Source<'p>> {
        let extent = self.extent();
        Some(match &self.0.step {
            Step::Missing | Step::Image(_) | Step::Color(_) | Step::Gradient(..) | Step::RoundedRect { .. } => {
                return self.prepare_leaf(setup);
            }
            Step::Moved { source, by, back } => {
                let is_aligned = by.is_shift() && back.x.fract() == 0.0 && back.y.fract() == 0.0;
                let source = Box::new(source.prepare_reduced(by, setup)?);
                Source::Moved { source, back: *back, is_aligned, batch: Batch::new() }
            }
            Step::Resized { source, scale } => {
                let area = source.extent().normalized();
                let by = Transform {
                    m11: 1.0 / scale.0,
                    m12: 0.0,
                    m21: 0.0,
                    m22: 1.0 / scale.1,
                    x: -area.x / scale.0,
                    y: -area.y / scale.1,
                };
                let source = Box::new(source.prepare_reduced(&by, setup)?);
                Source::Resized {
                    source,
                    corner: (area.x, area.y),
                    scale: *scale,
                    size: (extent.width, extent.height),
                    batch: Batch::new(),
                }
            }
            Step::Cropped(source) => Source::Cropped(Box::new(source.prepare(setup)?), extent, Batch::new()),
            Step::Mixed([front, base], blend) => {
                let sources = Box::new([front.prepare(setup)?, base.prepare(setup)?]);
                Source::Mixed { sources, blend: *blend, line: Vec::new() }
            }
            Step::Masked { pictures: [front, base, mask], by_alpha } => {
                let sources = Box::new([front.prepare(setup)?, base.prepare(setup)?, mask.prepare(setup)?]);
                Source::Masked { sources, by_alpha: *by_alpha, lines: [Vec::new(), Vec::new()], batch: Batch::new() }
            }
            Step::Tinted { source, .. } => {
                let filter = self.filter(setup)?;
                let tinted = Source::Filtered(Box::new(source.prepare(setup)?), filter);
                self.prepare_levels(tinted, setup)
            }
            Step::Cube { source, .. } | Step::VignetteAndGrain { source, .. } | Step::Adjusted { source, .. } => {
                let filter = self.filter(setup)?;
                Source::Filtered(Box::new(source.prepare(setup)?), filter)
            }
            Step::Blurred { source, sigma } => source.prepare_blurred(*sigma, setup)?,
        })
    }

    #[inline(never)]
    fn filter(&self, setup: &mut Setup) -> Option<Filter> {
        let (extent, space) = (self.extent(), setup.space);
        Some(match &self.0.step {
            Step::Tinted { tint, in_srgb, .. } => {
                Filter::Tint { tint: tint.clone(), linear: space.linear, converts: *in_srgb && space.is_linear_p3() }
            }
            Step::Cube { data, dimension, .. } if setup.reserve(data.len(), data.len() / 16) => {
                Filter::Cube(Arc::new(ColorCube::new(data, *dimension)?))
            }
            Step::VignetteAndGrain { vignette, grain, .. } => {
                Filter::Grain(Box::new(VignetteAndGrain::new(extent, *vignette, *grain)?))
            }
            Step::Adjusted { values, .. } => Filter::Adjustments(Box::new(AdjustmentFilter::new(extent, *values)?)),
            _ => return None,
        })
    }

    #[inline(never)]
    fn prepare_levels<'p>(&'p self, source: Source<'p>, setup: &mut Setup) -> Source<'p> {
        let Some(curves) = &self.0.curves else { return source };
        if curves.in_srgb && setup.space.is_linear_p3() {
            return source;
        }
        match setup.bitmap(&curves.image).filter(|bitmap| bitmap.is_unchanged()) {
            Some(bitmap) => {
                let source = match source {
                    Source::Filtered(source, filter) => Source::Filtered(source.without_levels(), filter),
                    source => source,
                };
                let levels = levels(setup.space, &curves.channels);
                Source::Levels { bitmap, levels, otherwise: Box::new(source) }
            }
            None => source,
        }
    }

    #[inline(never)]
    fn prepare_reduced<'p>(&'p self, by: &Transform, setup: &mut Setup) -> Option<Source<'p>> {
        let source = self.prepare(setup)?;
        let extent = self.extent();
        if is_unbounded(extent) || extent.is_missing() {
            return Some(source);
        }
        let Some((x, y)) = by.inverted().and_then(|back| axes(extent.normalized(), by, &back)) else {
            return Some(source);
        };
        let bitmap = match &self.0.step {
            Step::Image(image) => setup.bitmap(image),
            _ => None,
        };
        let is_whole = [x.lower, x.upper, y.lower, y.upper].iter().all(|side| side.fract() == 0.0);
        let rows = match bitmap {
            _ if !(x.filters && y.filters) => Rows::Points,
            Some(bitmap) => Rows::Bitmap(bitmap),
            None if is_whole => Rows::Source,
            None => Rows::Points,
        };
        let reduced = Reduced::new(source, rows, (x, y), setup.space.linear, self.cost());
        setup.work.tiles += reduced.tiles();
        Some(Source::Reduced(Box::new(reduced)))
    }

    #[inline(never)]
    fn prepare_blurred<'p>(&'p self, sigma: f64, setup: &mut Setup) -> Option<Source<'p>> {
        let area = self.extent().normalized();
        let (width, height) = (area.width.ceil() as usize, area.height.ceil() as usize);
        let kernel = Gaussian::new(width, height, sigma, self.cost(), |bytes, samples| setup.reserve(bytes, samples))?;
        let tiles = take(&mut setup.work.tiles);
        let source = self.prepare(setup)?;
        setup.work.threads = if setup.work.exact { 1 } else { threads(usize::MAX, 1) };
        let (right, top) = (area.max_x().next_down(), area.max_y().next_down());
        let column = |x: usize| least(right, area.x + x as f64 + 0.5);
        let row = |y: usize| least(top, area.y + y as f64 + 0.5);
        let work = &setup.work;
        let pixels = if work.exact {
            let mut source = source;
            kernel.apply(|x, y| {
                let x = x.clamp(0, width as isize - 1) as usize;
                let y = y.clamp(0, height as isize - 1) as usize;
                source.point(column(x), row(y), work)
            })
        } else {
            let reads_rows = area.x + (width - 1) as f64 + 0.5 < area.max_x() && source.is_near();
            let columns: Vec<f64> = (0..width).map(column).collect();
            kernel.apply_rows(width, height, || {
                let mut source = source.clone();
                let columns = &columns;
                move |y, line| {
                    if reads_rows {
                        source.row(area.x, row(y), line, work);
                    } else {
                        source.points_in_row(columns, row(y), line, work);
                    }
                }
            })?
        };
        setup.work.tiles = tiles;
        Some(Source::Blurred(Blurred {
            pixels: Arc::new(pixels),
            width: kernel.width(),
            height: kernel.height(),
            step: kernel.step() as f64,
            border: kernel.border() as f64,
            area,
        }))
    }
}

pub fn is_small(width: f64, height: f64) -> bool {
    let sides = 1.0..=LONGEST_SIDE;
    sides.contains(&width) && sides.contains(&height) && width * height <= MOST_PIXELS
}

fn axes(area: Rect, by: &Transform, back: &Transform) -> Option<(ReductionAxis, ReductionAxis)> {
    let (across, down) = (1.0 / back.m11.hypot(back.m21), 1.0 / back.m12.hypot(back.m22));
    let smallest = least(across, down);
    if !(smallest < 0.9) {
        return None;
    }
    let is_upright = most(by.m12.abs(), by.m21.abs()) < 1e-6 * smallest;
    let is_turned = most(by.m11.abs(), by.m22.abs()) < 1e-6 * smallest;
    let is_straight = is_upright || is_turned;
    let axis = |lower: f64, upper: f64, scale: f64, part: f64, shift: f64| {
        let filters = scale < 0.9;
        let step = if filters || is_straight { scale } else { 1.0 };
        let shift = if part < 0.0 { -shift } else { shift };
        ReductionAxis::new(lower, upper, step, if is_straight { shift } else { -lower * step }, filters)
    };
    let (x_part, x_shift) = if is_turned { (by.m12, by.y) } else { (by.m11, by.x) };
    let (y_part, y_shift) = if is_turned { (by.m21, by.x) } else { (by.m22, by.y) };
    let x = axis(area.x, area.max_x(), across, x_part, x_shift)?;
    let y = axis(area.y, area.max_y(), down, y_part, y_shift)?;
    Some((x, y))
}
