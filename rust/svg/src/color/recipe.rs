use super::effect::{ALPHA, Effect, FIRST_STEP, GRAPHIC, Joint, Operation, Transfer};
use super::film::PixelBox;
use super::look::Look;
use super::noise::Noise;
use super::region::{Rect, Units};
use super::tint::{self, Tint};
use super::tree::Tree;
use super::words::{Blend, Kind, Name};
use crate::number::{number, starts_number};
use crate::scan::{byte, is_space, trimmed, words};
use path_raster::Point;
use std::collections::HashMap;

#[derive(Clone, Copy)]
pub(super) struct Space {
    pub scale: Point,
    pub origin: Point,
    pub room: PixelBox,
    pub most_blur: f64,
}

impl Space {
    pub fn rect(self, rect: Rect) -> Rect {
        Rect::around(rect.corners().map(|point| [0, 1].map(|i| point[i] * self.scale[i] + self.origin[i])))
    }

    pub fn area(self, rect: Rect) -> PixelBox {
        if rect.is_empty() {
            return PixelBox::EMPTY;
        }
        let frame = self.rect(rect);
        PixelBox::from(Rect {
            low: frame.low.map(|value| (value + 0.001).floor()),
            high: frame.high.map(|value| (value - 0.001).ceil()),
        })
        .clamped(self.room)
    }
}

pub(super) struct Recipe<'a> {
    pub steps: Vec<Effect>,
    rects: Vec<Rect>,
    names: HashMap<&'a [u8], usize>,
    units: Units,
    pub rect: Option<Rect>,
    space: Space,
}

impl<'a> Recipe<'a> {
    pub fn new(units: Units, rect: Option<Rect>, space: Space) -> Self {
        Self { steps: Vec::new(), rects: Vec::new(), names: HashMap::new(), units, rect, space }
    }

    pub fn region(&self) -> PixelBox {
        self.rect.map_or(self.space.room, |rect| self.space.area(rect))
    }

    fn source(&self, name: Option<&[u8]>) -> usize {
        let last = if self.steps.is_empty() { GRAPHIC } else { self.steps.len() + FIRST_STEP - 1 };
        match name.filter(|name| !name.is_empty()) {
            Some(b"SourceGraphic") => GRAPHIC,
            Some(b"SourceAlpha") => ALPHA,
            Some(name) => self.names.get(name).copied().unwrap_or(last),
            None => last,
        }
    }

    fn rect_of(&self, source: usize) -> Option<Rect> {
        if source >= FIRST_STEP { Some(self.rects[source - FIRST_STEP]) } else { self.rect }
    }

    fn add(&mut self, operation: Operation, sources: Vec<usize>, rect: Option<Rect>, linear: bool) {
        let region = self.region();
        let area = rect.map_or(region, |rect| self.space.area(rect).clamped(region));
        self.steps.push(Effect { operation, sources, area, linear });
        self.rects.push(rect.unwrap_or(Rect::EMPTY));
    }

    fn blur(&mut self, source: usize, size: Point, rect: Option<Rect>, linear: bool) {
        self.add(Operation::Blur { size: size[0].min(self.space.most_blur), axis: 0 }, vec![source], rect, linear);
        self.add(
            Operation::Blur { size: size[1].min(self.space.most_blur), axis: 1 },
            vec![self.source(None)],
            rect,
            linear,
        );
    }

    fn shadow(&mut self, source: usize, size: Point, offset: Point, tint: Tint, rect: Option<Rect>, linear: bool) {
        let size = [0, 1].map(|i| size[i] * self.space.scale[i].abs());
        let offset = [0, 1].map(|i| offset[i] * self.space.scale[i]);
        self.blur(source, size, self.rect, linear);
        self.add(Operation::Move(offset), vec![self.source(None)], self.rect, linear);
        self.add(Operation::Tint(tint), vec![self.source(None)], self.rect, linear);
        self.add(Operation::Merge, vec![self.source(None), source], rect, linear);
    }

    fn remember(&mut self, result: Option<&'a [u8]>) {
        if let Some(result) = result {
            self.names.insert(result, self.steps.len() + FIRST_STEP - 1);
        }
    }

    pub fn element(&mut self, tree: &'a Tree, index: usize, look: &Look) -> bool {
        let attribute = |name| tree.attribute(index, name);
        let raw = |name| attribute(name).unwrap_or_default();
        let source = self.source(attribute(Name::In));
        let second = self.source(attribute(Name::In2));
        let mut sources = vec![source];
        let linear = look.is_linear_filter;
        let size = if self.units.is_box { self.units.bounds.size() } else { [1.0; 2] };
        let scale = [0, 1].map(|i| size[i] * self.space.scale[i]);
        let mut flood = look.own.flood_color.tint(look.color).unwrap_or(tint::CLEAR);
        flood[3] *= look.own.flood_opacity;
        let kind = tree.elements()[index].kind;
        if matches!(kind, Kind::GaussianBlur | Kind::DropShadow) {
            let rect = self.area(&sources, attribute);
            let blur = attribute(Name::StdDeviation).map(pair);
            if kind == Kind::GaussianBlur {
                let blur = blur.unwrap_or([0.0; 2]);
                let sizes = [0, 1].map(|i| blur[i].max(0.0) * scale[i].abs());
                self.blur(source, sizes, rect, linear);
            } else {
                let blur = blur.unwrap_or([2.0; 2]);
                let offset = [Name::Dx, Name::Dy].map(|name| attribute(name).and_then(first_number).unwrap_or(2.0));
                let blur = [0, 1].map(|i| blur[i].max(0.0) * size[i]);
                let offset = [0, 1].map(|i| offset[i] * size[i]);
                self.shadow(source, blur, offset, flood, rect, linear);
            }
            self.remember(attribute(Name::Result));
            return true;
        }
        let op = match kind {
            Kind::Offset => {
                let offset = [Name::Dx, Name::Dy].map(|name| first_number(raw(name)).unwrap_or_default());
                Operation::Move([0, 1].map(|i| offset[i] * scale[i]))
            }
            Kind::Flood => {
                sources.clear();
                Operation::Flood(flood)
            }
            Kind::Merge => {
                sources = tree
                    .children(index)
                    .filter(|&child| tree.elements()[child].kind == Kind::MergeNode)
                    .map(|child| self.source(tree.attribute(child, Name::In)))
                    .collect();
                Operation::Merge
            }
            Kind::Tile => Operation::Tile(
                self.rect_of(source).map_or(self.region(), |rect| self.space.area(rect).clamped(self.region())),
            ),
            Kind::Blend => {
                sources.push(second);
                Operation::Blend(Blend::of(tint::lowercased(raw(Name::Mode)).as_bytes()).unwrap_or(Blend::Normal))
            }
            Kind::Composite => {
                sources.push(second);
                let operator = raw(Name::Operator);
                if operator == b"arithmetic" {
                    let part = |name| first_number(raw(name)).unwrap_or_default() as f32;
                    Operation::Sum([Name::K1, Name::K2, Name::K3, Name::K4].map(part))
                } else {
                    Operation::Join(Joint::of(operator))
                }
            }
            Kind::ColorMatrix => {
                let items = numbers(raw(Name::Values)).map(|value| value as f32);
                match raw(Name::Type) {
                    b"saturate" => colors(saturation(items.into_iter().next().unwrap_or(1.0))),
                    b"hueRotate" => colors(turn(items.into_iter().next().unwrap_or_default())),
                    b"luminanceToAlpha" => colors([[0.0; 5], [0.0; 5], [0.0; 5], [0.2125, 0.7154, 0.0721, 0.0, 0.0]]),
                    _ => {
                        let values: Vec<_> = items.take(21).collect();
                        if let Ok(matrix) = <&[f32; 20]>::try_from(values.as_slice()) {
                            colors(*matrix.as_chunks::<5>().0.first_chunk::<4>().expect("four rows"))
                        } else {
                            Operation::Merge
                        }
                    }
                }
            }
            Kind::ComponentTransfer => {
                let lanes = [Kind::BlueLevels, Kind::GreenLevels, Kind::RedLevels, Kind::AlphaLevels];
                Operation::Levels(Box::new(lanes.map(|lane| {
                    let child = tree.children(index).filter(|&child| tree.elements()[child].kind == lane).last();
                    child.map_or(Transfer::Identity, |child| transfer(tree, child))
                })))
            }
            Kind::Morphology => {
                let radius = pair(raw(Name::Radius));
                if radius == [0.0; 2] || radius.iter().any(|&side| side < 0.0) {
                    Operation::Merge
                } else {
                    Operation::Spread {
                        size: [0, 1].map(|i| radius[i] * scale[i].abs()),
                        wider: raw(Name::Operator) == b"dilate",
                    }
                }
            }
            Kind::Turbulence => {
                sources.clear();
                let frequency = pair(raw(Name::BaseFrequency));
                let octaves = attribute(Name::NumOctaves).and_then(first_number).unwrap_or(1.0);
                let seed = first_number(raw(Name::Seed)).unwrap_or_default();
                let space = [self.space.scale, self.space.origin];
                let noise = Noise::new(raw(Name::Type) == b"fractalNoise", frequency, octaves, seed, space);
                if octaves < 1.0 || frequency.iter().any(|&side| side < 0.0) {
                    Operation::Merge
                } else if raw(Name::StitchTiles) == b"stitch" {
                    Operation::Noise(noise.stitched(self.area(&[], attribute).unwrap_or(Rect::EMPTY)))
                } else {
                    Operation::Noise(noise)
                }
            }
            Kind::EffectImage
            | Kind::DisplacementMap
            | Kind::ConvolveMatrix
            | Kind::DiffuseLighting
            | Kind::SpecularLighting => return false,
            _ => return true,
        };
        let area = self.area(if matches!(op, Operation::Tile(_)) { &[] } else { &sources }, attribute);
        self.add(op, sources, area, linear);
        self.remember(attribute(Name::Result));
        true
    }

    fn area(&self, sources: &[usize], attribute: impl Fn(Name) -> Option<&'a [u8]>) -> Option<Rect> {
        let rect = self.rect?;
        let standard =
            sources.iter().map(|&source| self.rect_of(source).unwrap_or(rect)).reduce(Rect::union).unwrap_or(rect);
        Some(self.units.rect(standard, attribute))
    }

    pub fn function(&mut self, name: &[u8], values: &[u8], color: Tint) -> bool {
        let source = self.source(None);
        if name == b"blur" {
            let size = self.units.length(values, 0).unwrap_or_default();
            if words(values).count() > 1 || size != 0.0 && (size < 0.0 || values.last().is_some_and(u8::is_ascii_digit))
            {
                return false;
            }
            self.blur(source, self.space.scale.map(|side| side.abs() * size), self.rect, false);
            return true;
        }
        if name == b"drop-shadow" {
            return self.function_shadow(source, values, color);
        }
        let mut amount = 1.0;
        if starts_number(byte(values, 0)) {
            amount = number(values).max(0.0) as f32;
            if values.ends_with(b"%") {
                amount = (number(values).max(0.0) / 100.0) as f32;
            }
        }
        let diagonal = |slope, offset, alpha| {
            colors([
                [slope, 0.0, 0.0, 0.0, offset],
                [0.0, slope, 0.0, 0.0, offset],
                [0.0, 0.0, slope, 0.0, offset],
                [0.0, 0.0, 0.0, alpha, 0.0],
            ])
        };
        let operation = match name {
            b"brightness" => diagonal(amount, 0.0, 1.0),
            b"contrast" => diagonal(amount, (1.0 - amount) / 2.0, 1.0),
            b"invert" => {
                let amount = amount.min(1.0);
                diagonal(1.0 - 2.0 * amount, amount, 1.0)
            }
            b"opacity" => diagonal(1.0, 0.0, amount.min(1.0)),
            b"sepia" => {
                let sepia = [[0.393, 0.769, 0.189], [0.349, 0.686, 0.168], [0.272, 0.534, 0.131]];
                let part = 1.0 - amount.min(1.0);
                let rows = std::array::from_fn(|row| {
                    if row == 3 {
                        return [0.0, 0.0, 0.0, 1.0, 0.0];
                    }
                    std::array::from_fn(|column| {
                        if column > 2 {
                            return 0.0;
                        }
                        let level = sepia[row][column];
                        let base = if row == column { 1.0 } else { 0.0 };
                        level + (base - level) * part
                    })
                });
                colors(rows)
            }
            b"grayscale" => colors(saturation(1.0 - amount.min(1.0))),
            b"saturate" => colors(saturation(amount)),
            b"hue-rotate" => {
                let turns = [
                    (b"grad".as_slice(), 0.9),
                    (b"rad".as_slice(), 180.0 / std::f64::consts::PI),
                    (b"turn".as_slice(), 360.0),
                ];
                let scale = turns
                    .into_iter()
                    .find_map(|(suffix, scale)| {
                        let start = values.len().checked_sub(suffix.len())?;
                        values[start..].eq_ignore_ascii_case(suffix).then_some(scale)
                    })
                    .unwrap_or(1.0);
                colors(turn((number(values) * scale) as f32))
            }
            _ => return false,
        };
        self.add(operation, vec![source], self.rect, false);
        true
    }

    fn function_shadow(&mut self, source: usize, mut values: &[u8], color: Tint) -> bool {
        let mut lengths = Vec::new();
        let mut tint = None;
        for _ in 0..4 {
            if values.is_empty() {
                break;
            }
            let mut depth = 0;
            let end = values
                .iter()
                .position(|&byte| {
                    if byte == b'(' {
                        depth += 1;
                    }
                    if byte == b')' {
                        depth -= 1;
                    }
                    is_space(byte) && depth == 0
                })
                .unwrap_or(values.len());
            let word = &values[..end];
            let next = if word.eq_ignore_ascii_case(b"currentcolor") { Some(color) } else { tint::parse(word) };
            if let Some(next) = next {
                if tint.is_some() {
                    return false;
                }
                tint = Some((lengths.len(), next));
            } else if let Some(length) = self.units.length(word, 0) {
                lengths.push(length);
            } else {
                return false;
            }
            values = trimmed(&values[end..]).1;
        }
        if !values.is_empty()
            || !matches!(lengths.len(), 2 | 3)
            || tint.is_some_and(|(index, _)| index != 0 && index != lengths.len())
        {
            return false;
        }
        let blur = lengths.get(2).copied().unwrap_or_default().max(0.0);
        let tint = tint.map_or(color, |(_, tint)| tint);
        self.shadow(source, [blur; 2], [lengths[0], lengths[1]], tint, self.rect, false);
        true
    }
}

fn pair(text: &[u8]) -> Point {
    let mut items = numbers(text);
    let first = items.next().unwrap_or_default();
    [first, items.next().unwrap_or(first)]
}

fn first_number(text: &[u8]) -> Option<f64> {
    numbers(text).next()
}

fn numbers(text: &[u8]) -> impl Iterator<Item = f64> + '_ {
    let usable =
        text.iter().all(|byte| byte.is_ascii_digit() || crate::scan::is_space(*byte) || b"+-.,eE".contains(byte));
    tint::numbers(text).map(|(value, _)| if value.is_finite() { value } else { 0.0 }).take(if usable {
        usize::MAX
    } else {
        0
    })
}

fn transfer(tree: &Tree, index: usize) -> Transfer {
    let value = |name, fallback| tree.attribute(index, name).map_or(fallback, number);
    match tree.attribute(index, Name::Type).unwrap_or_default() {
        word @ (b"table" | b"discrete") => Transfer::Table(
            tint::numbers(tree.attribute(index, Name::TableValues).unwrap_or_default())
                .map(|(value, _)| value)
                .collect(),
            word == b"discrete",
        ),
        b"linear" => Transfer::Linear(value(Name::Slope, 1.0), value(Name::Intercept, 0.0)),
        b"gamma" => Transfer::Gamma(value(Name::Amplitude, 1.0), value(Name::Exponent, 1.0), value(Name::Offset, 0.0)),
        _ => Transfer::Identity,
    }
}

fn colors(rows: [[f32; 5]; 4]) -> Operation {
    let column = |index: usize| [rows[2][index], rows[1][index], rows[0][index], rows[3][index]];
    Operation::Colors([2, 1, 0, 3, 4].map(column))
}

fn saturation(s: f32) -> [[f32; 5]; 4] {
    [
        [0.213 + 0.787 * s, 0.715 - 0.715 * s, 0.072 - 0.072 * s, 0.0, 0.0],
        [0.213 - 0.213 * s, 0.715 + 0.285 * s, 0.072 - 0.072 * s, 0.0, 0.0],
        [0.213 - 0.213 * s, 0.715 - 0.715 * s, 0.072 + 0.928 * s, 0.0, 0.0],
        [0.0, 0.0, 0.0, 1.0, 0.0],
    ]
}

fn turn(degrees: f32) -> [[f32; 5]; 4] {
    let (s, c) = (degrees / 180.0 * std::f32::consts::PI).sin_cos();
    [
        [0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0.0, 0.0],
        [0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0.0, 0.0],
        [0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0.0, 0.0],
        [0.0, 0.0, 0.0, 1.0, 0.0],
    ]
}
