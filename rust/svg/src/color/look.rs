use super::letters::{LetterLook, font_size, lines};
use super::paint::{Paint, Reference};
use super::tint::{self, Tint, fraction, lowercased};
use super::tree::{Declaration, Span, Tree};
use super::words::{Blend, Name};
use crate::matrix::Matrix;
use crate::number::{Reach, pixels, starts_number};
use crate::scan::{byte, find_byte, is_separator, prefix, words};
use std::f32::consts::PI;
use std::sync::Arc;

pub const FONT_SIZE: f32 = 16.0;
const MOST_DASHES: usize = 1024;
const LONGEST_ORDER: usize = 64;
const LONGEST_BLEND: usize = 16;
const LONGEST_ORIGIN: usize = 64;
const MOST_VARIABLES: usize = 256;
const MOST_STEPS: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Own {
    pub opacity: f32,
    pub stop_color: Paint,
    pub stop_opacity: f32,
    pub flood_color: Paint,
    pub flood_opacity: f32,
    pub is_shown: bool,
    pub overflows: bool,
    pub background: Tint,
    pub is_alpha_mask: bool,
    pub is_isolated: bool,
    pub blend: Blend,
    pub clip: Option<Reference>,
    pub clip_shape: Option<Span>,
    pub mask: Option<Reference>,
    pub filter: Option<Span>,
    pub matrix: Option<Matrix>,
    pub origin: Option<[f32; 2]>,
    pub keeps_stroke_width: bool,
}

impl Own {
    pub const PLAIN: Self = Self {
        opacity: 1.0,
        stop_color: Paint::BLACK,
        stop_opacity: 1.0,
        flood_color: Paint::BLACK,
        flood_opacity: 1.0,
        is_shown: true,
        overflows: false,
        background: tint::CLEAR,
        is_alpha_mask: false,
        is_isolated: false,
        blend: Blend::Normal,
        clip: None,
        clip_shape: None,
        mask: None,
        filter: None,
        matrix: None,
        origin: None,
        keeps_stroke_width: false,
    };
}

#[derive(Clone, Debug, PartialEq)]
pub struct Look {
    pub own: Own,
    pub color: Tint,
    pub fill: Paint,
    pub fill_opacity: f32,
    pub stroke: Option<Paint>,
    pub stroke_opacity: f32,
    pub width: f32,
    pub miter_limit: f32,
    pub cap: u8,
    pub join: u8,
    pub dashes: Option<Arc<[f64]>>,
    pub dash_offset: f32,
    pub font_size: f32,
    pub is_even_odd: bool,
    pub clips_even_odd: bool,
    pub is_visible: bool,
    pub strokes_first: bool,
    pub is_linear_filter: bool,
    pub is_smooth: bool,
    pub letters: LetterLook,
    pub markers: [Option<Reference>; 3],
    pub variables: Option<Arc<[(Span, Span)]>>,
}

impl Look {
    pub const PLAIN: Self = Self {
        own: Own::PLAIN,
        color: tint::BLACK,
        fill: Paint::BLACK,
        fill_opacity: 1.0,
        stroke: None,
        stroke_opacity: 1.0,
        width: 1.0,
        miter_limit: 4.0,
        cap: 0,
        join: 0,
        dashes: None,
        dash_offset: 0.0,
        font_size: FONT_SIZE,
        is_even_odd: false,
        clips_even_odd: false,
        is_visible: true,
        strokes_first: false,
        is_linear_filter: true,
        is_smooth: true,
        letters: LetterLook::PLAIN,
        markers: [None; 3],
        variables: None,
    };

    pub fn read(&mut self, tree: &Tree, declarations: &[Declaration], view: [f32; 2]) {
        if tree.has_variables {
            let declarations = self.without_variables(tree, declarations);
            self.read_plain(tree, &declarations, view);
        } else {
            self.read_plain(tree, declarations, view);
        }
    }

    fn without_variables(&mut self, tree: &Tree, declarations: &[Declaration]) -> Vec<Declaration> {
        let own = declarations.iter().filter(|it| it.name == Name::Variable).map(|it| tree.definition(it.value()));
        if own.clone().next().is_some() {
            let mut all = self.variables.as_deref().unwrap_or_default().to_vec();
            for (name, value) in own.clone() {
                match place_of(tree, &all, name) {
                    Ok(place) => all[place].1 = value,
                    Err(place) if all.len() < MOST_VARIABLES => all.insert(place, (name, value)),
                    Err(_) => {}
                }
            }
            for (name, _) in own {
                if let Ok(place) = place_of(tree, &all, name) {
                    all[place].1 = resolved(tree, &all, all[place].1);
                }
            }
            self.variables = Some(all.into());
        }
        let all = self.variables.as_deref().unwrap_or_default();
        declarations.iter().map(|it| Declaration::new(it.name, resolved(tree, all, it.value()))).collect()
    }

    fn read_plain(&mut self, tree: &Tree, declarations: &[Declaration], view: [f32; 2]) {
        self.own = Own::PLAIN;
        (self.letters.alignment, self.letters.shift) = (None, None);
        let mut starts = [0; Name::MarkerEnd as usize + 1];
        let looks = declarations.iter().enumerate().filter(|(_, it)| it.name.is_of_a_look());
        for (index, it) in looks.clone() {
            if tree.text(it.value()).eq_ignore_ascii_case(b"inherit") {
                starts[it.name as usize] = index + 1;
            }
        }
        let mut looks = looks.filter(|&(index, it)| index >= starts[it.name as usize]).map(|(_, it)| it);
        let outer = self.font_size;
        let mut moves = [None; 3];
        let mut decoration = None;
        for declaration in looks.clone().filter(|it| matches!(it.name, Name::Font | Name::FontSize)) {
            let size = font_size(declaration.name, tree.text(declaration.value()), outer);
            self.font_size = size.unwrap_or(self.font_size);
        }
        let diagonal = ((view[0] * view[0] + view[1] * view[1]) / 2.0).sqrt();
        for declaration in looks.clone() {
            let place = declaration.value();
            if let Name::CssTranslate | Name::CssRotate | Name::CssScale = declaration.name {
                let step = declaration.name as usize - Name::CssTranslate as usize;
                replace(&mut moves[step], one_move(declaration.name, tree.text(place), self.font_size, view).map(Some));
            } else if declaration.name == Name::TextDecoration {
                replace(&mut decoration, lines(tree.text(place)).map(Some));
            } else if declaration.name == Name::TransformOrigin {
                replace(&mut self.own.origin, origin(tree.text(place), self.font_size, view).map(Some));
            } else if declaration.name == Name::Transform {
                self.own.matrix = Some(Matrix::parse(tree.text(place), self.font_size, view));
            } else {
                self.take(tree, declaration.name, tree.text(place), place, diagonal);
            }
        }
        self.letters.lines |= decoration.unwrap_or(0);
        let animation = looks.clone().rfind(|it| matches!(it.name, Name::Animation | Name::AnimationName));
        let is_animated = animation.is_some_and(|it| !tree.text(it.value()).eq_ignore_ascii_case(b"none"));
        let [translate, rotate, scale] = if is_animated { [None; 3] } else { moves };
        for step in [scale, rotate, translate].into_iter().flatten() {
            self.own.matrix = Some(self.own.matrix.unwrap_or(Matrix::IDENTITY).followed_by(&step));
        }
        if self.own.opacity == 0.0 {
            let animation = looks.rfind(|it| it.name == Name::Animation);
            let end = animation.and_then(|it| tree.opacity_after(tree.text(it.value())));
            replace(&mut self.own.opacity, end);
        }
    }

    fn take(&mut self, tree: &Tree, name: Name, value: &[u8], place: Span, diagonal: f32) {
        let is = |word: &[u8]| value.eq_ignore_ascii_case(word);
        let font_size = self.font_size;
        let own = &mut self.own;
        let paint = || Paint::parse(tree, value);
        match name {
            Name::Color => replace(&mut self.color, tint::parse(value)),
            Name::Fill => replace(&mut self.fill, paint()),
            Name::Stroke => self.stroke = paint().or(self.stroke),
            Name::FillOpacity => replace(&mut self.fill_opacity, fraction(value)),
            Name::StrokeOpacity => replace(&mut self.stroke_opacity, fraction(value)),
            Name::StrokeWidth => {
                replace(&mut self.width, length(value, font_size, diagonal).filter(|&width| width >= 0.0));
            }
            Name::StrokeMiterLimit => {
                replace(&mut self.miter_limit, length(value, font_size, 0.0).filter(|&limit| limit >= 1.0));
            }
            Name::StrokeLineCap => replace(&mut self.cap, choice(value, &[b"butt", b"round", b"square"])),
            Name::StrokeLineJoin => replace(&mut self.join, choice(value, &[b"miter", b"round", b"bevel"])),
            Name::StrokeDashOffset => replace(&mut self.dash_offset, length(value, font_size, diagonal)),
            Name::StrokeDashArray => self.dashes = dashes(value, font_size, diagonal),
            Name::FillRule => replace(&mut self.is_even_odd, rule(value)),
            Name::ClipRule => replace(&mut self.clips_even_odd, rule(value)),
            Name::Visibility => {
                let state = choice(value, &[b"visible", b"hidden", b"collapse"]);
                replace(&mut self.is_visible, state.map(|state| state == 0));
            }
            Name::PaintOrder => replace(&mut self.strokes_first, strokes_first(value)),
            Name::Opacity => replace(&mut own.opacity, fraction(value)),
            Name::Animation => {}
            Name::Display => own.is_shown = !is(b"none"),
            Name::Overflow => own.overflows = is(b"visible") || is(b"auto"),
            Name::Background => {
                let end = find_byte(value, 0, b')').map_or(value.len(), |place| place + 1);
                own.background = tint::parse(&value[..end]).unwrap_or(tint::CLEAR);
            }
            Name::BackgroundColor => replace(&mut own.background, tint::parse(value)),
            Name::ClipPath => {
                own.clip = Reference::parse(tree, value);
                own.clip_shape = find_byte(value, 0, b'(').map(|_| place);
            }
            Name::Mask => own.mask = Reference::parse(tree, value),
            Name::Filter => own.filter = (!is(b"none")).then_some(place),
            Name::MixBlendMode => {
                replace(&mut own.blend, Blend::of(lowercased(prefix(value, LONGEST_BLEND)).as_bytes()))
            }
            Name::Isolation => own.is_isolated = is(b"isolate"),
            Name::FloodColor => replace(&mut own.flood_color, paint()),
            Name::FloodOpacity => replace(&mut own.flood_opacity, fraction(value)),
            Name::ColorInterpolationFilters => {
                let space = choice(value, &[b"srgb", b"linearrgb", b"auto"]);
                replace(&mut self.is_linear_filter, space.map(|space| space > 0));
            }
            Name::ImageRendering => {
                self.is_smooth = !(is(b"pixelated") || is(b"crisp-edges") || is(b"optimizespeed"));
            }
            Name::MaskType => own.is_alpha_mask = is(b"alpha"),
            Name::VectorEffect => own.keeps_stroke_width = is(b"non-scaling-stroke"),
            Name::StopColor => replace(&mut own.stop_color, paint()),
            Name::StopOpacity => replace(&mut own.stop_opacity, fraction(value)),
            Name::Marker => self.markers = [Reference::parse(tree, value); 3],
            Name::MarkerStart => self.markers[0] = Reference::parse(tree, value),
            Name::MarkerMid => self.markers[1] = Reference::parse(tree, value),
            Name::MarkerEnd => self.markers[2] = Reference::parse(tree, value),
            _ => self.letters.read(name, value, place, font_size),
        }
    }
}

fn place_of(tree: &Tree, variables: &[(Span, Span)], name: Span) -> Result<usize, usize> {
    variables.binary_search_by_key(&tree.text(name), |&(known, _)| tree.text(known))
}

fn resolved(tree: &Tree, variables: &[(Span, Span)], mut value: Span) -> Span {
    for _ in 0..MOST_STEPS {
        let Some((name, fallback)) = tree.variable(value) else {
            break;
        };
        let Some(next) = place_of(tree, variables, name).ok().map(|place| variables[place].1).or(fallback) else {
            break;
        };
        value = next;
    }
    value
}

fn one_move(name: Name, value: &[u8], font_size: f32, view: [f32; 2]) -> Option<Matrix> {
    let mut parts = words(prefix(value, LONGEST_ORIGIN));
    let (first, second, more) = (parts.next()?, parts.next(), parts.next());
    if first.eq_ignore_ascii_case(b"none") {
        return Some(Matrix::IDENTITY);
    }
    match name {
        Name::CssTranslate if more.is_none() => {
            let y = second.map_or(Some(0.0), |word| length(word, font_size, view[1]))?;
            Some(Matrix::moved(length(first, font_size, view[0])?, y))
        }
        Name::CssRotate if second.is_none() => {
            let units: [(&[u8], f32); 4] = [(b"grad", 0.9), (b"turn", 360.0), (b"rad", 180.0 / PI), (b"deg", 1.0)];
            let (number, size) = units.iter().find_map(|&(unit, size)| {
                let start = first.len().checked_sub(unit.len())?;
                first[start..].eq_ignore_ascii_case(unit).then_some((&first[..start], size))
            })?;
            Some(Matrix::rotation(plain(number)? * size))
        }
        Name::CssScale if more.is_none() => {
            let side = |word: &[u8]| match word.strip_suffix(b"%") {
                Some(part) => Some(plain(part)? / 100.0),
                None => plain(word),
            };
            let x = side(first)?;
            Some(Matrix::new(x, 0.0, 0.0, second.map_or(Some(x), side)?, 0.0, 0.0))
        }
        _ => None,
    }
}

fn plain(word: &[u8]) -> Option<f32> {
    std::str::from_utf8(word).ok()?.parse::<f32>().ok().filter(|value| value.is_finite())
}

fn replace<T>(known: &mut T, value: Option<T>) {
    if let Some(value) = value {
        *known = value;
    }
}

fn length(value: &[u8], font_size: f32, whole: f32) -> Option<f32> {
    let length = starts_number(byte(value, 0)).then(|| pixels(value, font_size, Reach::of(whole)));
    length.filter(|length| length.is_finite())
}

pub(super) fn origin(value: &[u8], font_size: f32, view: [f32; 2]) -> Option<[f32; 2]> {
    let mut parts = words(prefix(value, LONGEST_ORIGIN));
    let first = parts.next()?;
    let second = parts.next().unwrap_or(b"center");
    let is = |word: &[u8], known: &[u8]| word.eq_ignore_ascii_case(known);
    let is_upright = |word| is(word, b"top") || is(word, b"bottom");
    let is_level = |word| is(word, b"left") || is(word, b"right");
    let pair = if is_upright(first) || is_level(second) { [second, first] } else { [first, second] };
    let side = |word: &[u8], whole: f32| match choice(word, &[b"left", b"top", b"center", b"right", b"bottom"]) {
        Some(index) => Some([0.0, 0.0, 0.5, 1.0, 1.0][usize::from(index)] * whole),
        None => length(word, font_size, whole),
    };
    Some([side(pair[0], view[0])?, side(pair[1], view[1])?])
}

fn choice(value: &[u8], words: &[&[u8]]) -> Option<u8> {
    words.iter().position(|word| value.eq_ignore_ascii_case(word)).map(|index| index as u8)
}

fn rule(value: &[u8]) -> Option<bool> {
    choice(value, &[b"nonzero", b"evenodd"]).map(|rule| rule == 1)
}

fn strokes_first(value: &[u8]) -> Option<bool> {
    let mut first = None;
    for word in words(prefix(value, LONGEST_ORDER)) {
        let part = choice(word, &[b"normal", b"fill", b"stroke", b"markers"])?;
        first = first.or((part != 3).then_some(part));
    }
    Some(first == Some(2))
}

fn dashes(value: &[u8], font_size: f32, diagonal: f32) -> Option<Arc<[f64]>> {
    let mut sizes = Vec::new();
    let mut rest = value;
    while let Some(end) = rest.iter().position(|&byte| is_separator(byte)) {
        if sizes.len() == MOST_DASHES {
            break;
        }
        if end > 0 {
            sizes.push(length(&rest[..end], font_size, diagonal)?);
        }
        rest = &rest[end + 1..];
    }
    if !rest.is_empty() {
        sizes.push(length(rest, font_size, diagonal)?);
    }
    let is_drawn =
        sizes.len() <= MOST_DASHES && sizes.iter().all(|&size| size >= 0.0) && sizes.iter().any(|&size| size > 0.0);
    let times = 1 + sizes.len() % 2;
    is_drawn.then(|| sizes.iter().cycle().take(sizes.len() * times).map(|&size| f64::from(size)).collect())
}
