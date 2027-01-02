use super::affine::Affine;
use super::budget::{Limits, Stats};
use super::canvas::{Canvas, Image, Sheet};
use super::clip_shape::ClipShape;
use super::film::{Film, PixelBox};
use super::frame::Frame;
use super::geometry::trace;
use super::gradient::KeptStops;
use super::kept::Kept;
use super::look::Look;
use super::marker::{self, Context};
use super::paint::{Paint, Reference};
use super::pattern::TileKey;
use super::picture::{PictureReader, Pictures};
use super::region::{Rect, Units};
use super::shade::Shade;
use super::text::{self, FontReader, TypeCase};
use super::texture::{Texture, TexturePixels};
use super::tint;
use super::tree::{Declaration, Tree};
use super::words::{Blend, Kind, Name};
use crate::bounds::Bounds;
use crate::line;
use crate::matrix::Matrix;
use crate::memory::{Error, Memory};
use crate::number::{Reach, pixels, starts_number};
use crate::scan::byte;
use path_raster::{Bend, Cap, Contours, Join, Line, Lines, Point, Rule, Stroke};
use std::borrow::Cow;
use std::collections::HashMap;
use std::rc::Rc;

pub(super) const DEPTH: usize = 64;
pub(super) const TOLERANCE: f64 = 0.04;
const WORK_OF_AN_ELEMENT: usize = 16;

pub struct Painter<'a> {
    pub(super) tree: &'a Tree,
    pub(super) canvas: Box<Canvas>,
    pub(super) outline: line::Lines,
    pub(super) path: Vec<usize>,
    pub(super) lines: Lines,
    dashes: Lines,
    pub(super) pieces: Contours,
    pub(super) pixel: f64,
    room: Option<[f32; 2]>,
    pub(super) layer: Affine,
    tiles: HashMap<TileKey, Rc<TexturePixels>>,
    pub(super) stops: HashMap<usize, KeptStops>,
    pub(super) image_only: HashMap<usize, bool>,
    pub(super) kept: Kept,
    pub(super) pictures: Pictures<'a>,
    pub(super) fonts: TypeCase<'a>,
    pub(super) leaves_out_filters: bool,
}

#[derive(Clone)]
pub struct Spot<'a> {
    pub look: Box<Look>,
    pub matrix: Affine,
    pub view: [f32; 2],
    room: [Option<&'a [u8]>; 2],
    pub(super) window: Option<[Point; 4]>,
    pub(super) opacity: f32,
    pub(super) is_clip: bool,
    is_masked: bool,
    pub(super) veil: Option<Rc<Sheet>>,
    pub(super) depth: usize,
    pub(super) top: usize,
    pub(super) context: Option<Rc<Context<'a>>>,
}

impl<'a> Spot<'a> {
    pub(super) fn new(look: Look, matrix: Affine, view: [f32; 2]) -> Self {
        Self {
            look: Box::new(look),
            matrix,
            view,
            room: [None; 2],
            window: None,
            opacity: 1.0,
            is_clip: false,
            is_masked: false,
            veil: None,
            depth: 0,
            top: 0,
            context: None,
        }
    }

    pub(super) fn inherit_for_marker(&mut self, user: &Self, context: Rc<Context<'a>>) {
        self.depth = user.depth;
        self.opacity = user.opacity;
        self.is_masked = user.is_masked;
        self.veil = user.veil.clone();
        self.context = Some(context);
    }

    pub(super) fn set_window(&mut self, room: [f32; 2]) {
        let [x, y] = room.map(f64::from);
        self.window = Some([[0.0, 0.0], [x, 0.0], [x, y], [0.0, y]].map(|corner| self.matrix.point(corner)));
    }
}

#[derive(Clone, Copy)]
pub(super) struct Ink {
    paint: Paint,
    opacity: f32,
    is_stroke: bool,
}

#[derive(Clone)]
pub(super) struct Part<'a> {
    pub spot: Box<Spot<'a>>,
    children: Vec<usize>,
    inks: Vec<Ink>,
    has_markers: bool,
    is_picture: bool,
    pub(super) line: Option<Rc<text::Line>>,
    count: usize,
    blend: Blend,
    veils: Vec<Rc<Sheet>>,
}

#[derive(Clone, Copy, PartialEq)]
enum Layer {
    None,
    Usual,
    Extra,
}

impl<'a> Painter<'a> {
    pub fn image(
        tree: &'a Tree,
        frame: Option<&Frame>,
        size: [f32; 2],
        scale: f64,
        limits: Limits,
        reader: Option<&'a dyn PictureReader>,
        fonts: Option<&'a dyn FontReader>,
    ) -> Result<Image, Error> {
        Self::render_with_stats(tree, frame, size, scale, limits, fonts, reader, true).map(|(image, _)| image)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn render_with_stats(
        tree: &'a Tree,
        frame: Option<&Frame>,
        size: [f32; 2],
        scale: f64,
        limits: Limits,
        fonts: Option<&'a dyn FontReader>,
        pictures: Option<&'a dyn PictureReader>,
        leaves_out_filters: bool,
    ) -> Result<(Image, Stats), Error> {
        let canvas = Canvas::new(size.map(|side| f64::from(side) * scale), limits)?;
        let mut painter = Self::new(tree, Box::new(canvas));
        painter.fonts = TypeCase::new(fonts);
        painter.pictures = Pictures::new(pictures);
        painter.leaves_out_filters = leaves_out_filters;
        painter.paint_viewport(frame, size, scale);
        painter.canvas.finish()
    }

    #[allow(clippy::too_many_arguments)]
    pub fn probe_resources(
        tree: &'a Tree,
        frame: Option<&Frame>,
        size: [f32; 2],
        scale: f64,
        limits: Limits,
        fonts: Option<&'a dyn FontReader>,
        pictures: Option<&'a dyn PictureReader>,
    ) -> Result<(), Error> {
        let canvas = Canvas::new_probe(size.map(|side| f64::from(side) * scale), limits)?;
        let mut painter = Self::new(tree, Box::new(canvas));
        painter.fonts = TypeCase::new(fonts);
        painter.pictures = Pictures::new(pictures);
        painter.leaves_out_filters = false;
        painter.paint_viewport(frame, size, scale);
        Ok(())
    }

    pub(super) fn paint_viewport(&mut self, frame: Option<&Frame>, size: [f32; 2], scale: f64) {
        self.pixel = scale;
        let declared = self.tree.attribute(0, Name::ViewBox).and_then(Frame::parse);
        self.room = (declared.as_ref() == frame).then_some(size);
        let mut spot = Spot::new(Look::PLAIN, Affine::scaled(scale), size);
        if let Some(frame) = frame {
            self.fit(&mut spot, frame, size, 0);
        }
        self.paint(0, &spot);
    }

    pub(super) fn picture_extent(
        tree: &'a Tree,
        size: [f32; 2],
        reader: Option<&'a dyn PictureReader>,
    ) -> Result<Option<Bounds>, Error> {
        Self::extent(tree, size, None, reader, true, true)
    }

    pub(super) fn extent(
        tree: &'a Tree,
        size: [f32; 2],
        fonts: Option<&'a dyn FontReader>,
        pictures: Option<&'a dyn PictureReader>,
        has_pictures: bool,
        leaves_out_filters: bool,
    ) -> Result<Option<Bounds>, Error> {
        let canvas = Canvas::new([1.0; 2], Limits::PICTURE)?;
        let mut painter = Self::new(tree, Box::new(canvas));
        painter.fonts = TypeCase::new(fonts);
        painter.pictures = Pictures::with_flag(pictures, has_pictures);
        painter.leaves_out_filters = leaves_out_filters;
        let root = Spot::new(Look::PLAIN, Affine::IDENTITY, size);
        let bounds = painter.enter(0, &root).and_then(|spot| painter.bounds(&spot));
        painter.canvas.image()?;
        Ok(bounds)
    }

    pub(super) fn new(tree: &'a Tree, canvas: Box<Canvas>) -> Self {
        Self {
            tree,
            canvas,
            outline: line::Lines::new(Memory::of(0)),
            path: Vec::new(),
            lines: Lines::new(),
            dashes: Lines::new(),
            pieces: Contours::new(),
            pixel: 1.0,
            room: None,
            layer: Affine::IDENTITY,
            tiles: HashMap::new(),
            stops: HashMap::new(),
            image_only: HashMap::new(),
            kept: Kept::default(),
            pictures: Pictures::default(),
            fonts: TypeCase::default(),
            leaves_out_filters: true,
        }
    }

    #[cfg(test)]
    pub(super) fn for_test(tree: &'a Tree, canvas: Canvas, fonts: &'a dyn FontReader) -> Self {
        let mut painter = Self::new(tree, Box::new(canvas));
        painter.fonts = TypeCase::new(Some(fonts));
        painter
    }

    pub(super) fn path_contains(&mut self, spot: &Spot, index: usize) -> bool {
        self.kept.asks(index);
        self.is_above(spot, index)
    }

    pub(super) fn is_above(&self, spot: &Spot, index: usize) -> bool {
        self.path[..spot.depth].contains(&index)
    }

    #[inline(never)]
    pub(super) fn tile_pixels(
        &mut self,
        key: TileKey,
        content: Affine,
        view: [f32; 2],
        user: &Spot,
    ) -> Option<Rc<TexturePixels>> {
        self.kept.paints_aside = true;
        if let Some(texture) = self.tiles.get(&key) {
            return Some(Rc::clone(texture));
        }
        let bytes = key.size[0] * key.size[1] * 4;
        if !self.canvas.budget.has_room(bytes) {
            self.tiles.clear();
        }
        let mut tile = self.canvas.open_tile(key.size)?;
        let outline = std::mem::replace(&mut self.outline, line::Lines::new(Memory::of(0)));
        let lines = std::mem::take(&mut self.lines);
        let kept = std::mem::take(&mut self.kept);
        let depth = user.depth;
        std::mem::swap(&mut self.canvas, &mut tile);
        let look = self.inherited(key.owner);
        let spot = Box::new(Spot { depth, ..Spot::new(look, content, view) });
        let drawn = self.enter(key.owner, &spot).is_some_and(|entered| {
            for child_index in self.children(&entered) {
                self.paint(child_index, &entered);
            }
            true
        });
        if !self.canvas.budget.has_room(bytes) {
            self.tiles.clear();
        }
        self.path.truncate(depth);
        std::mem::swap(&mut self.canvas, &mut tile);
        self.outline = outline;
        self.lines = lines;
        self.kept = kept;
        let texture = Rc::new(self.canvas.finish_tile(tile, drawn)?);
        self.tiles.insert(key, Rc::clone(&texture));
        Some(texture)
    }

    fn fit(&self, spot: &mut Spot, frame: &Frame, room: [f32; 2], index: usize) {
        let aspect = self.tree.attribute(index, Name::PreserveAspectRatio).unwrap_or_default();
        spot.matrix = Affine::from(frame.matrix(room, aspect)).followed_by(&spot.matrix);
        spot.view = frame.size;
    }

    pub(super) fn kind_at(&self, spot: &Spot) -> Kind {
        self.kind(self.path[spot.depth - 1])
    }

    pub(super) fn kind(&self, index: usize) -> Kind {
        self.tree.elements()[index].kind
    }

    pub(super) fn attempt<Result>(&mut self, draw: impl FnOnce(&mut Self) -> Option<Result>) -> Option<Result> {
        let depth = self.canvas.depth();
        let outer = self.canvas.budget.attempt()?;
        let result = draw(self);
        let is_done = self.canvas.finish_attempt(outer, depth, result.is_some());
        result.filter(|_| is_done)
    }

    fn apart<Result>(&mut self, index: usize, draw: impl FnOnce(&mut Self) -> Option<Result>) -> Option<Result> {
        match self.kind(index) {
            Kind::Image => self.attempt(draw),
            kind if kind.is_text() => {
                let depth = self.canvas.depth();
                let outer = self.canvas.budget.aside()?;
                let result = draw(self);
                self.canvas.finish_aside(outer, depth);
                result
            }
            _ => draw(self),
        }
    }

    pub(super) fn paint(&mut self, index: usize, parent: &Spot<'a>) {
        self.apart(index, |painter| {
            painter.draw(index, parent);
            Some(())
        });
    }

    #[inline(never)]
    fn draw(&mut self, index: usize, parent: &Spot<'a>) {
        let Some(mut part) = self.part(index, parent) else { return };
        if part.count > 0 {
            self.draw_part(&mut part);
        } else if !part.spot.is_clip
            && (!part.children.is_empty() || part.spot.look.own.filter.is_some() && !self.kind(index).is_text())
        {
            self.attempt(|painter| {
                painter.draw_part(&mut part);
                Some(())
            });
        }
        self.release(&mut part);
    }

    #[inline(never)]
    fn part(&mut self, index: usize, parent: &Spot<'a>) -> Option<Box<Part<'a>>> {
        let mut spot = self.enter(index, parent)?;
        if index == 0 {
            let shade = Shade::solid(spot.look.own.background, 1.0);
            self.paint_texture(self.canvas.corners(), &shade, parent);
            spot.look.own.is_isolated |= self.tree.has_blends && shade.is_visible();
        }
        let children = self.children(&spot);
        let mut part = Box::new(Part {
            spot,
            children,
            inks: Vec::new(),
            has_markers: false,
            is_picture: false,
            line: None,
            count: 0,
            blend: Blend::Normal,
            veils: Vec::new(),
        });
        if part.children.is_empty() {
            self.add_inks(index, &mut part);
        } else {
            part.count = part.children.iter().filter(|&&child| self.kind(child) != Kind::Image).count();
        }
        if !part.spot.is_clip {
            let own = &part.spot.look.own;
            part.spot.opacity *= own.opacity;
            part.blend = own.blend;
        }
        Some(part)
    }

    pub(super) fn inks_for_look(&self, look: &Look, is_clip: bool) -> Vec<Ink> {
        if is_clip {
            return vec![Ink { paint: Paint::WHITE, opacity: 1.0, is_stroke: false }];
        }
        let fill = Ink { paint: look.fill, opacity: look.fill_opacity, is_stroke: false };
        let stroke = look.stroke.filter(|_| look.width > 0.0);
        let stroke = stroke.map(|paint| Ink { paint, opacity: look.stroke_opacity, is_stroke: true });
        let inks = if look.strokes_first { [stroke, Some(fill)] } else { [Some(fill), stroke] };
        inks.into_iter().flatten().filter(|ink| !ink.paint.is_none()).collect()
    }

    fn add_inks(&mut self, index: usize, part: &mut Part<'a>) {
        let kind = self.kind(index);
        if kind.is_text() {
            if self.fonts.has_reader() {
                if let Some(line) = self.build_line(&part.spot) {
                    part.count = 2;
                    part.line = Some(Rc::new(line));
                }
            } else {
                self.canvas.budget.leave_out();
            }
            return;
        }
        let Spot { look, is_clip, .. } = &*part.spot;
        if kind == Kind::Image && look.is_visible && !is_clip {
            if self.pictures.reader.is_some() {
                part.count = 1;
                part.is_picture = true;
            } else {
                self.canvas.budget.leave_out();
            }
            return;
        }
        if !look.is_visible || !kind.is_shape() {
            return;
        }
        part.count = 1;
        if *is_clip {
            part.inks.push(Ink { paint: Paint::WHITE, opacity: 1.0, is_stroke: false });
            return;
        }
        part.inks = self.inks_for_look(look, false);
        part.count = part.inks.len();
        if look.markers.iter().any(Option::is_some) {
            part.count = 2;
            part.has_markers = marker::has_corners(kind)
                && look.markers.iter().any(|reference| self.target(*reference, Kind::Marker).is_some());
        }
    }

    pub(super) fn target(&self, reference: Option<Reference>, kind: Kind) -> Option<usize> {
        reference?.target.filter(|&target| self.kind(target) == kind)
    }

    #[inline(never)]
    fn draw_part(&mut self, part: &mut Part<'a>) {
        if part.spot.opacity <= 0.0 {
            return;
        }
        let window = self.canvas.window;
        self.narrow(&part.spot);
        let is_cut = self.cut(part);
        self.canvas.window = window;
        if !is_cut {
            return;
        }
        let (opacity, veil) = (part.spot.opacity, part.spot.veil.clone());
        let layer = self.begin(part);
        if layer != Layer::None {
            (part.spot.opacity, part.spot.is_masked, part.spot.veil) = (1.0, false, None);
        }
        if part.spot.look.own.filter.is_some() && !part.spot.is_clip {
            self.paint_filter(part);
        } else {
            self.paint_all(part);
        }
        if layer != Layer::None {
            self.canvas.end(opacity, veil.as_deref(), part.blend, layer == Layer::Extra);
        }
    }

    #[inline(never)]
    pub(super) fn paint_all(&mut self, part: &mut Part<'a>) {
        if !self.cut_window(part) {
            return;
        }
        for &child in &part.children {
            self.paint(child, &part.spot);
        }
        if part.is_picture {
            let index = self.path[part.spot.depth - 1];
            self.paint_picture(index, &part.spot);
        } else if part.line.is_some() {
            self.paint_letters(part);
        } else if !part.inks.is_empty() || part.has_markers {
            self.paint_shape(part);
        }
    }

    #[inline(never)]
    pub(super) fn filter_source(
        &mut self,
        part: &Part<'a>,
        area: PixelBox,
        matrix: Affine,
        window: Affine,
    ) -> Option<Film> {
        let mut tile = self.canvas.open_tile(area.size())?;
        let kept = std::mem::take(&mut self.kept);
        let depth = part.spot.depth;
        std::mem::swap(&mut self.canvas, &mut tile);
        let mut local = Box::new(part.clone());
        local.veils.clear();
        let spot = &mut *local.spot;
        spot.move_window(window);
        (spot.opacity, spot.is_masked, spot.veil, spot.matrix) = (1.0, false, None, matrix);
        self.paint_all(&mut local);
        self.release(&mut local);
        self.path.truncate(depth);
        std::mem::swap(&mut self.canvas, &mut tile);
        self.kept = kept;
        self.canvas.finish_film(tile, area.low)
    }

    #[inline(never)]
    pub(super) fn probe_filter_source(
        &mut self,
        part: &Part<'a>,
        area: PixelBox,
        matrix: Affine,
        window: Affine,
    ) -> Option<()> {
        let mut tile = self.canvas.open_tile(area.size())?;
        let kept = std::mem::take(&mut self.kept);
        let depth = part.spot.depth;
        std::mem::swap(&mut self.canvas, &mut tile);
        let mut local = Box::new(part.clone());
        local.veils.clear();
        let spot = &mut *local.spot;
        spot.move_window(window);
        (spot.opacity, spot.is_masked, spot.veil, spot.matrix) = (1.0, false, None, matrix);
        self.paint_all(&mut local);
        self.release(&mut local);
        self.path.truncate(depth);
        std::mem::swap(&mut self.canvas, &mut tile);
        self.kept = kept;
        self.canvas.finish_probe_film(tile).then_some(())
    }

    pub(super) fn place_filter(&mut self, film: &Film, matrix: Affine, spot: &Spot, started: &mut bool) -> Option<()> {
        if film.area.is_empty() {
            return Some(());
        }
        let texture = Rc::new(film.texture(&mut self.canvas.budget)?);
        let top = Affine { origin: film.area.low.map(f64::from), ..Affine::IDENTITY }.followed_by(&matrix);
        let shade = Shade::Texture(Texture::new(texture, top, spot.opacity, false, true)?);
        let box_size = film.area.size().map(|side| side as f64);
        let corners = Rect { low: [0.0; 2], high: box_size }.corners();
        *started = true;
        self.paint_texture(corners.map(|point| top.point(point)), &shade, spot);
        Some(())
    }

    pub(super) fn paint_texture(&mut self, corners: [Point; 4], shade: &Shade, spot: &Spot) {
        self.pieces.clear();
        self.pieces.push(corners);
        self.canvas.paint(&self.pieces, Rule::NonZero, shade, spot.veil.as_deref());
    }

    #[inline(never)]
    pub(super) fn filter_bounds(&mut self, spot: &Spot<'a>) -> Option<Rect> {
        let children = self.children(spot);
        if children.is_empty() {
            if self.kind_at(spot).is_text() && self.fonts.has_reader() {
                return self.text_filter_bounds(spot);
            }
            let rect: Rect = self.bounds(spot)?.into();
            let look = &spot.look;
            let line = if look.stroke.is_some_and(|paint| !paint.is_none()) {
                f64::from(look.width) * f64::from(if look.join == 0 { look.miter_limit.max(1.5) } else { 1.5 })
            } else {
                0.0
            };
            let (line, kept) =
                if look.own.keeps_stroke_width { (0.0, self.kept_reach(line, &self.layer)) } else { (line, 0.0) };
            let Some(markers) = self.marker_reach(spot) else {
                return Some(Rect::EVERYTHING);
            };
            return Some(rect.grown((line.max(markers * 1.5) * spot.matrix.scale()).max(kept)));
        }
        let mut bounds: Option<Rect> = None;
        for child in children {
            let Some(inner) = self.enter(child, spot) else {
                continue;
            };
            let rect = if !inner.is_clip && inner.look.own.filter.is_some() {
                Some(Rect::EVERYTHING)
            } else {
                self.filter_bounds(&inner)
            };
            if let Some(rect) = rect {
                bounds = Some(bounds.map_or(rect, |known| known.union(rect)));
            }
        }
        bounds
    }

    fn begin(&mut self, part: &Part<'a>) -> Layer {
        let own = &part.spot.look.own;
        let is_faded = part.spot.opacity < 1.0 || part.spot.is_masked;
        if part.count > 1 && is_faded {
            self.canvas.begin();
            return Layer::Usual;
        }
        let is_cut = own.clip_shape.is_some() || self.target(own.clip, Kind::ClipPath).is_some();
        let holds_blends = self.tree.has_blends && !part.children.is_empty() && (is_faded || is_cut);
        let is_apart = part.blend != Blend::Normal || own.is_isolated || holds_blends;
        let needs_layer = !part.spot.is_clip && (is_apart || is_faded && part.children.len() > 1);
        if needs_layer && self.attempt(|painter| painter.canvas.begin().then_some(())).is_some() {
            Layer::Extra
        } else {
            Layer::None
        }
    }

    fn release(&mut self, part: &mut Part<'a>) {
        part.spot.veil = None;
        part.spot.context = None;
        for veil in part.veils.drain(..).filter_map(Rc::into_inner) {
            self.canvas.release(veil);
        }
    }

    pub(super) fn cut_window(&mut self, part: &mut Part<'a>) -> bool {
        let Some(window) = part.spot.window.take() else {
            return true;
        };
        if self.canvas.is_probe {
            return true;
        }
        self.pieces.clear();
        self.pieces.push(window);
        let veil = self.veil(Rule::NonZero, part.spot.veil.as_deref());
        cover(part, veil)
    }

    #[inline(never)]
    fn cut(&mut self, part: &mut Part<'a>) -> bool {
        if (part.spot.is_clip || part.spot.look.own.filter.is_none()) && !self.cut_window(part) {
            return false;
        }
        if let Some(clip) = self.target(part.spot.look.own.clip, Kind::ClipPath) {
            let veil = self.mask(clip, &part.spot, true);
            if !self.canvas.is_probe && !cover(part, veil) {
                return false;
            }
        }
        if !self.canvas.is_probe
            && let Some(shape) = part.spot.look.own.clip_shape
        {
            let veil = self.attempt(|painter| painter.clip_shape(painter.tree.text(shape), &part.spot));
            cover(part, veil);
        }
        if !part.spot.is_clip
            && let Some(mask) = self.target(part.spot.look.own.mask, Kind::Mask)
        {
            part.spot.is_masked = true;
            let veil = self.mask(mask, &part.spot, false);
            return self.canvas.is_probe || cover(part, veil);
        }
        true
    }

    pub(super) fn veil(&mut self, rule: Rule, veil: Option<&Sheet>) -> Option<Sheet> {
        self.canvas.begin();
        self.canvas.paint(&self.pieces, rule, &Shade::solid(tint::WHITE, 1.0), None);
        self.canvas.end_as_veil(true, veil)
    }

    #[inline(never)]
    pub(super) fn draw_mask(&mut self, target: usize, user: &Spot<'a>, is_clip: bool) -> Option<Sheet> {
        if self.path_contains(user, target) {
            return None;
        }
        let look = self.inherited(target);
        let init_spot = Spot { is_clip, depth: user.depth, ..Spot::new(look, user.matrix, user.view) };
        let mut spot = self.enter(target, &init_spot)?;
        let units = if is_clip { Name::ClipPathUnits } else { Name::MaskContentUnits };
        if self.tree.attribute(target, units).is_some_and(|value| value.eq_ignore_ascii_case(b"objectBoundingBox")) {
            let bounds = self.box_of(user)?;
            self.path.truncate(user.depth);
            self.path.push(target);
            spot.matrix = Affine::from(bounds).followed_by(&spot.matrix);
        }
        let inner = is_clip.then(|| self.target(spot.look.own.clip, Kind::ClipPath)).flatten();
        let mut outer = spot.clone();
        let is_of_box = |clip| {
            self.tree.attribute(clip, Name::ClipPathUnits).is_some_and(|value| value.eq_ignore_ascii_case(b"objectBoundingBox"))
        };
        if inner.is_some_and(|inner| !is_of_box(inner)) {
            outer.matrix = user.matrix;
        }
        let mut part = Box::new(Part {
            spot,
            children: Vec::new(),
            inks: Vec::new(),
            has_markers: false,
            is_picture: false,
            line: None,
            count: 0,
            blend: Blend::Normal,
            veils: Vec::new(),
        });
        let mut result = None;
        let is_cut = if self.canvas.is_probe {
            if is_clip && let Some(inner) = inner {
                let _ = self.mask(inner, &outer, true);
            }
            true
        } else if is_clip {
            inner.is_none_or(|inner| {
                let veil = self.mask(inner, &outer, true);
                cover(&mut part, veil)
            })
        } else {
            self.cut_mask_region(target, user, &mut part)
        };
        if is_cut {
            self.canvas.begin();
            for child in self.children(&part.spot) {
                self.paint(child, &part.spot);
            }
            result = self.canvas.end_as_veil(is_clip || part.spot.look.own.is_alpha_mask, user.veil.as_deref());
        }
        self.release(&mut part);
        result
    }

    fn cut_mask_region(&mut self, target: usize, user: &Spot<'a>, part: &mut Part<'a>) -> bool {
        self.attempt(|painter| {
            let region = painter.mask_region(target, user);
            painter.path.truncate(user.depth);
            painter.path.push(target);
            let Some(region) = region else {
                return Some(false);
            };
            if painter.canvas.is_covered_by(&region) {
                return Some(true);
            }
            painter.pieces.clear();
            painter.pieces.push(region);
            let veil = painter.veil(Rule::NonZero, part.spot.veil.as_deref());
            Some(cover(part, veil))
        })
        .unwrap_or(true)
    }

    fn mask_region(&mut self, target: usize, user: &Spot<'a>) -> Option<[Point; 4]> {
        let tree = self.tree;
        let attribute = |name| tree.attribute(target, name);
        let is_box = !attribute(Name::MaskUnits).is_some_and(|units| units.eq_ignore_ascii_case(b"userSpaceOnUse"));
        let bounds = if is_box { Rect::from(self.box_of(user)?) } else { Rect::EMPTY };
        if !self.canvas.budget.allows(tree.elements()[target].cost as usize) {
            return None;
        }
        let units = Units { is_box, bounds, view: user.view, font_size: user.look.font_size };
        let size = if is_box { bounds.size() } else { user.view.map(f64::from) };
        let low = [0, 1].map(|axis| bounds.low[axis] - size[axis] * 0.1);
        let high = [0, 1].map(|axis| low[axis] + size[axis] * 1.2);
        let region = units.rect(Rect { low, high }, attribute);
        (!region.is_empty()).then(|| region.corners().map(|corner| user.matrix.point(corner)))
    }

    #[inline(never)]
    fn clip_shape(&mut self, text: &[u8], spot: &Spot<'a>) -> Option<Sheet> {
        if Reference::parse(self.tree, text).is_some() || !self.canvas.budget.allows(text.len()) {
            return None;
        }
        let Bounds { left, top, right, bottom } = self.box_of(spot)?;
        let look = &spot.look;
        let kind = self.kind(self.path[spot.depth - 1]);
        let is_shape = kind.is_shape();
        let has_stroke = (is_shape || kind == Kind::Text) && look.stroke.is_some_and(|stroke| !stroke.is_none());
        let width = f64::from(look.width);
        let width = if look.own.keeps_stroke_width { self.kept_reach(width, &spot.matrix) } else { width };
        let reach = if has_stroke { width / if is_shape { 2.0 } else { 1.0 } } else { 0.0 };
        let low = [left, top].map(|side| f64::from(side) - reach);
        let high = [right, bottom].map(|side| f64::from(side) + reach);
        let shape = ClipShape::parse(text, low, high, look.font_size)?;
        let attributes = shape.attributes.iter().map(|(name, value)| (*name, value.as_bytes()));
        trace(shape.kind, attributes, spot.view, look.font_size, false, &mut self.outline).ok()?;
        self.flatten::<false>(TOLERANCE / spot.matrix.scale(), 16, 0);
        self.place(false, &spot.matrix);
        self.veil(if shape.is_even_odd { Rule::EvenOdd } else { Rule::NonZero }, spot.veil.as_deref())
    }

    pub(super) fn box_of(&mut self, spot: &Spot<'a>) -> Option<Bounds> {
        let local = Box::new(Spot { matrix: Affine::IDENTITY, ..spot.clone() });
        self.bounds(&local)
    }

    #[inline(never)]
    fn bounds(&mut self, spot: &Spot<'a>) -> Option<Bounds> {
        let index = self.path[spot.depth - 1];
        let kind = self.kind(index);
        if kind == Kind::Image {
            return self.picture_bounds(index, spot);
        }
        if kind.is_text() {
            if self.fonts.has_reader() {
                return self.text_bounds(spot);
            }
            self.canvas.budget.leave_out();
            return None;
        }
        if kind.is_shape() {
            self.trace(spot, false);
            let points = &mut self.outline.points;
            if points.is_empty() || !self.canvas.budget.allows(points.len()) {
                return None;
            }
            for point in points.as_chunks_mut::<2>().0 {
                *point = spot.matrix.point(point.map(f64::from)).map(|value| value as f32);
            }
            return self.bounds_of_outline();
        }
        let mut known: Option<Bounds> = None;
        for child in self.children(spot) {
            let bounds = self.apart(child, |painter| {
                let spot = painter.enter(child, spot)?;
                painter.bounds(&spot)
            });
            let Some(bounds) = bounds else {
                continue;
            };
            known = Some(known.map_or(bounds, |known| known.union(bounds)));
        }
        known
    }

    pub(super) fn bounds_of_outline(&self) -> Option<Bounds> {
        let of_path = |path: &line::Path| Bounds::of_curves(&self.outline.points[path.points.clone()]);
        self.outline.paths.iter().filter_map(of_path).reduce(Bounds::union)
    }

    #[inline(never)]
    pub(super) fn enter(&mut self, index: usize, parent: &Spot<'a>) -> Option<Box<Spot<'a>>> {
        let (tree, budget) = (self.tree, &mut self.canvas.budget);
        if parent.depth == DEPTH {
            budget.refuse();
            return None;
        }
        if !budget.allows(WORK_OF_AN_ELEMENT) {
            return None;
        }
        let is_linked = |&user: &usize| tree.elements()[user].kind == Kind::Use && tree.link(user) == Some(index);
        let top = if self.path[..parent.depth].last().is_some_and(is_linked) { index } else { parent.top };
        let declarations = tree.declarations_below(top, index, |cost| budget.allows(cost))?;
        self.path.truncate(parent.depth);
        self.path.push(index);
        let mut spot = Box::new(Spot { depth: parent.depth + 1, top, room: [None; 2], window: None, ..parent.clone() });
        spot.look.read(tree, &declarations, parent.view);
        let kind = self.kind(index);
        if !spot.look.own.is_shown && !matches!(kind, Kind::ClipPath | Kind::Mask | Kind::Marker | Kind::Pattern) {
            return None;
        }
        if index == 0
            && let Some(room) = self.room
        {
            self.turn_whole(&mut spot, &declarations, room);
        } else if !matches!(kind, Kind::Mask | Kind::Marker | Kind::Pattern)
            && let Some(matrix) = spot.look.own.matrix
        {
            let turned = matrix.around(spot.look.own.origin.unwrap_or_default());
            spot.matrix = Affine::from(turned).followed_by(&spot.matrix);
        }
        let font_size = spot.look.font_size;
        let length = |value: Option<&[u8]>, whole| {
            let value = value.filter(|value| starts_number(byte(value, 0)))?;
            Some(pixels(value, font_size, Reach::of(whole)))
        };
        let attribute = |name| tree.attribute(index, name);
        let step = || {
            let x = length(attribute(Name::X), parent.view[0]).unwrap_or(0.0);
            let y = length(attribute(Name::Y), parent.view[1]).unwrap_or(0.0);
            Affine::from(Matrix::moved(x, y))
        };
        let sides = [Name::Width, Name::Height];
        if kind == Kind::Use {
            spot.matrix = step().followed_by(&spot.matrix);
            spot.room = sides.map(attribute);
        } else if kind == Kind::ForeignObject {
            let room = [0, 1].map(|axis| length(attribute(sides[axis]), parent.view[axis]).unwrap_or(0.0));
            if spot.is_clip || !room.iter().all(|side| side.is_finite() && *side > 0.0) {
                return None;
            }
            spot.matrix = step().followed_by(&spot.matrix);
            if !spot.look.own.overflows {
                spot.set_window(room);
            }
            spot.view = room;
        } else if index != 0 && matches!(kind, Kind::Svg | Kind::Symbol) {
            let room = [0, 1].map(|axis| {
                let side = parent.room[axis].or_else(|| attribute(sides[axis]));
                length(side, parent.view[axis]).unwrap_or(parent.view[axis])
            });
            if !(room[0] > 0.0 && room[1] > 0.0) {
                return None;
            }
            spot.matrix = step().followed_by(&spot.matrix);
            if !spot.look.own.overflows {
                spot.set_window(room);
            }
            spot.view = room;
            if let Some(frame) = attribute(Name::ViewBox).and_then(Frame::parse) {
                self.fit(&mut spot, &frame, room, index);
            }
        } else if kind == Kind::Marker && !marker::place_marker(tree, index, &mut spot) {
            return None;
        }
        Some(spot)
    }

    fn turn_whole(&self, spot: &mut Spot, declarations: &[Declaration], room: [f32; 2]) {
        let mut look = Look::PLAIN;
        look.read(self.tree, declarations, room);
        let Some(matrix) = look.own.matrix else {
            return;
        };
        let middle = room.map(|side| side / 2.0);
        let mut turned = Affine::from(matrix.around(look.own.origin.unwrap_or(middle)));
        turned.origin = turned.origin.map(|place| place * self.pixel);
        let matrix = spot.matrix.followed_by(&turned);
        if !look.own.overflows {
            spot.matrix = Affine::scaled(self.pixel).followed_by(&turned);
            spot.set_window(room);
        }
        spot.matrix = matrix;
    }

    pub(super) fn children(&mut self, spot: &Spot) -> Vec<usize> {
        let tree = self.tree;
        let path = &self.path[..spot.depth];
        let kept = &mut self.kept;
        let index = path[spot.depth - 1];
        let kind_of = |index: usize| tree.elements()[index].kind;
        let is_drawn = |child: &usize| kind_of(*child).is_drawn() || tree.elements()[*child].has_xhtml_label;
        match kind_of(index) {
            Kind::Use => {
                let is_drawn = |&target: &usize| {
                    kept.asks(target);
                    !path.contains(&target) && (is_drawn(&target) || kind_of(target) == Kind::Symbol)
                };
                return tree.link(index).filter(is_drawn).into_iter().collect();
            }
            Kind::Group
            | Kind::Svg
            | Kind::Symbol
            | Kind::Anchor
            | Kind::Switch
            | Kind::ClipPath
            | Kind::Mask
            | Kind::Marker
            | Kind::Pattern => {}
            _ => return Vec::new(),
        }
        if !self.canvas.budget.allows(tree.children(index).count()) {
            return Vec::new();
        }
        if kind_of(index) == Kind::Switch {
            let is_known =
                |&child: &usize| !tree.elements()[child].is_conditional && kind_of(child) != Kind::ForeignObject;
            return tree.children(index).find(|child| is_known(child) && is_drawn(child)).into_iter().collect();
        }
        tree.children(index).filter(is_drawn).collect()
    }

    pub(super) fn inherited(&mut self, index: usize) -> Look {
        let parents = |index: usize| self.tree.elements()[index].parent();
        let path: Vec<usize> = std::iter::successors(parents(index), |&parent| parents(parent)).collect();
        let mut look = Look::PLAIN;
        for parent in path.into_iter().rev() {
            self.read(parent, &mut look);
        }
        look
    }

    pub(super) fn read(&mut self, index: usize, look: &mut Look) {
        let budget = &mut self.canvas.budget;
        let declarations = self.tree.declarations(index, |cost| budget.allows(cost)).unwrap_or_default();
        look.read(self.tree, &declarations, [0.0; 2]);
    }

    pub(super) fn trace(&mut self, spot: &Spot, records_joints: bool) {
        let index = self.path[spot.depth - 1];
        let element = &self.tree.elements()[index];
        self.outline.restart(Memory::of(0));
        if !self.canvas.budget.allows(element.cost as usize) {
            return;
        }
        let mut declarations = Cow::Borrowed(self.tree.attributes(index));
        if self.tree.sets_shapes && matches!(element.kind, Kind::Rect | Kind::Circle | Kind::Ellipse) {
            let budget = &mut self.canvas.budget;
            declarations = self.tree.declarations_below(spot.top, index, |cost| budget.allows(cost)).unwrap_or_default();
        }
        let attributes = declarations.iter().map(|it| (it.name, self.tree.text(it.value())));
        if trace(element.kind, attributes, spot.view, spot.look.font_size, records_joints, &mut self.outline).is_err() {
            self.outline.restart(Memory::of(0));
            self.canvas.budget.refuse();
        }
    }

    pub(super) fn flatten<const IS_LIMITED: bool>(&mut self, tolerance: f64, work_of_a_point: usize, mut room: usize) {
        let Self { lines, outline, canvas, .. } = self;
        lines.clear();
        if !tolerance.is_finite() {
            return;
        }
        for path in &outline.paths {
            let (points, _) = outline.points[path.points.clone()].as_chunks::<2>();
            let point = |index: usize| points[index].map(f64::from);
            let mut fits = |points: usize| {
                if !IS_LIMITED {
                    return true;
                }
                let Some(left) = room.checked_sub(points) else { return false };
                room = left;
                true
            };
            if !fits(1) {
                canvas.budget.refuse();
                return;
            }
            if !canvas.budget.allows_points(1) {
                return;
            }
            let mut start = point(0);
            lines.start(start);
            for index in (1..points.len()).step_by(3) {
                let end = point(index + 2);
                let bend = Bend::new(start, point(index), point(index + 1), end, tolerance);
                if !fits(bend.parts()) {
                    canvas.budget.refuse();
                    return;
                }
                if !canvas.budget.allows_lines(bend.parts() * work_of_a_point) {
                    return;
                }
                lines.curve(&bend);
                start = end;
            }
            if path.is_closed {
                lines.close();
            }
        }
    }

    fn place(&mut self, is_stroke: bool, matrix: &Affine) {
        if !is_stroke {
            self.pieces.clear();
            self.pieces.append(self.lines.contours());
        }
        for point in self.pieces.points_mut() {
            *point = matrix.point(*point);
        }
    }

    #[inline(never)]
    fn paint_shape(&mut self, part: &Part<'a>) {
        let spot = &part.spot;
        let look = &spot.look;
        if !self.canvas.is_probe || part.has_markers || part.inks.iter().any(|ink| ink.paint.server.is_some()) {
            self.trace(spot, part.has_markers);
        }
        let even_odd = if spot.is_clip { look.clips_even_odd } else { look.is_even_odd };
        self.paint_inks(spot, &part.inks, None, even_odd, 16);
        if part.has_markers {
            let bounds = self.bounds_of_outline();
            let outline = std::mem::replace(&mut self.outline, line::Lines::new(Memory::of(0)));
            self.paint_markers(&outline, spot, bounds);
            self.outline = outline;
        }
    }

    pub(super) fn paint_inks(
        &mut self,
        spot: &Spot<'a>,
        inks: &[Ink],
        bounds: Option<Bounds>,
        even_odd: bool,
        work_of_a_point: usize,
    ) {
        if self.canvas.is_probe {
            for &ink in inks {
                if let Some(source) = marker::source(ink.paint, spot, bounds)
                    && source.paint.server.is_some()
                {
                    let opacity = ink.opacity * spot.opacity;
                    let _ = self.attempt(|painter| painter.pattern(&source, spot, opacity).map(|_| ()));
                }
            }
            return;
        }
        let tolerance = TOLERANCE / spot.matrix.scale();
        if !inks.is_empty() || bounds.is_some() {
            self.flatten::<false>(tolerance, work_of_a_point, 0);
        }
        for &ink in inks {
            let Some(source) = marker::source(ink.paint, spot, bounds) else {
                continue;
            };
            let opacity = ink.opacity * spot.opacity;
            let rule = if even_odd && !ink.is_stroke { Rule::EvenOdd } else { Rule::NonZero };
            let covered = source.paint.server.is_some()
                && self
                    .attempt(|painter| {
                        let shade = painter.pattern(&source, spot, opacity)?;
                        painter.paint_ink(spot, ink, tolerance, rule, &shade);
                        Some(())
                    })
                    .is_some();
            if !covered && let Some(shade) = self.shade(&source, opacity) {
                self.paint_ink(spot, ink, tolerance, rule, &shade);
            }
        }
    }

    pub(super) fn kept_reach(&self, width: f64, matrix: &Affine) -> f64 {
        let Some(back) = matrix.inverse() else { return 0.0 };
        width * self.pixel * back.across.iter().chain(&back.down).fold(0.0, |sum, side| sum + side.abs())
    }

    fn paint_ink(&mut self, spot: &Spot, ink: Ink, tolerance: f64, rule: Rule, shade: &Shade) {
        let mut matrix = spot.matrix;
        if ink.is_stroke && spot.look.own.keeps_stroke_width {
            if spot.matrix.inverse().is_none() {
                return;
            }
            matrix = Affine::scaled(self.pixel);
            let own = spot.matrix.followed_by(&Affine::scaled(self.pixel.recip()));
            let moved = moved(&self.lines, &own);
            let lines = std::mem::replace(&mut self.lines, moved);
            self.stroke(spot, TOLERANCE / self.pixel);
            self.lines = lines;
        } else if ink.is_stroke {
            self.stroke(spot, tolerance);
        }
        self.place(ink.is_stroke, &matrix);
        self.canvas.paint(&self.pieces, rule, shade, spot.veil.as_deref());
    }

    pub(super) fn declared_path_length(&self, index: usize) -> Option<f32> {
        self.tree
            .attribute(index, Name::PathLength)
            .and_then(|value| std::str::from_utf8(value).ok()?.trim().parse::<f32>().ok())
            .filter(|length| length.is_finite() && *length >= 0.0)
    }

    fn dash_scale(&mut self, spot: &Spot) -> Option<f64> {
        let index = self.path[spot.depth - 1];
        let declared = self.declared_path_length(index);
        let Some(declared) = declared.filter(|_| self.kind(index).is_shape()) else { return Some(1.0) };
        if declared == 0.0 {
            return Some(0.0);
        }
        let mut length = 0.0;
        for line in self.lines.iter() {
            let points = line.points;
            if !self.canvas.budget.allows(points.len()) {
                return None;
            }
            let segments = points.windows(2).map(|pair| [pair[0], pair[1]]);
            let closing = line.is_closed.then(|| [points[points.len() - 1], points[0]]);
            for [from, to] in segments.chain(closing) {
                let (dx, dy) = (to[0] - from[0], to[1] - from[1]);
                length += (dx * dx + dy * dy).sqrt();
            }
        }
        Some(if length.is_finite() && length > 0.0 { length / f64::from(declared) } else { 1.0 })
    }

    fn stroke(&mut self, spot: &Spot, tolerance: f64) {
        let look = &spot.look;
        let scale = if look.dashes.is_some() { self.dash_scale(spot) } else { Some(1.0) };
        let Self { lines, dashes, pieces, canvas, .. } = self;
        pieces.clear();
        let Some(scale) = scale else { return };
        let lines = if let Some(sizes) = &look.dashes
            && scale > 0.0
        {
            dashes.clear();
            for line in lines.iter() {
                if !dash(line, sizes, f64::from(look.dash_offset), scale, dashes, |count| match count {
                    Step::Part => canvas.budget.allows(1),
                    Step::Point => canvas.budget.allows_points(1),
                }) {
                    return;
                }
            }
            dashes
        } else {
            lines
        };
        let (cap, join) = (Cap::from(i32::from(look.cap)), Join::from(i32::from(look.join)));
        let stroke = Stroke::new(f64::from(look.width), f64::from(look.miter_limit), cap, join, tolerance);
        for line in lines.iter() {
            let count = stroke.outline(line, canvas.budget.points(), pieces);
            if !canvas.budget.allows_points(count) {
                pieces.clear();
                return;
            }
        }
    }
}

fn moved(lines: &Lines, matrix: &Affine) -> Lines {
    let mut moved = Lines::new();
    for line in lines.iter() {
        for (index, (&point, &is_inside_curve)) in line.points.iter().zip(line.inside_curve).enumerate() {
            if index == 0 {
                moved.start(matrix.point(point));
            } else {
                moved.line(matrix.point(point), is_inside_curve);
            }
        }
        if line.is_closed {
            moved.close();
        }
    }
    moved
}

fn cover(part: &mut Part, veil: Option<Sheet>) -> bool {
    let Some(veil) = veil.map(Rc::new) else {
        return false;
    };
    part.spot.veil = Some(Rc::clone(&veil));
    part.veils.push(veil);
    true
}

enum Step {
    Part,
    Point,
}

fn dash(
    line: Line,
    sizes: &[f64],
    offset: f64,
    scale: f64,
    dashes: &mut Lines,
    mut allows: impl FnMut(Step) -> bool,
) -> bool {
    let size = |part: usize| sizes[part] * scale;
    let sum = sizes.iter().fold(0.0, |sum, size| sum + size) * scale;
    let mut left = (offset * scale) % sum;
    if left < 0.0 {
        left += sum;
    }
    let mut part = 0;
    while left > 0.0 && left >= size(part) {
        if !allows(Step::Part) {
            return false;
        }
        left -= size(part);
        part = (part + 1) % sizes.len();
    }
    left = size(part) - left;
    let mut is_open = part % 2 == 0;
    if is_open {
        dashes.start(line.points[0]);
    }
    let count = line.points.len();
    for index in 1..count + usize::from(line.is_closed) {
        let end = line.points[index % count];
        let mut start = line.points[index - 1];
        let way = [end[0] - start[0], end[1] - start[1]];
        let mut rest = (way[0] * way[0] + way[1] * way[1]).sqrt();
        while left < rest {
            if !allows(Step::Point) {
                return false;
            }
            start = [0, 1].map(|axis| start[axis] + (end[axis] - start[axis]) * (left / rest));
            rest -= left;
            if is_open {
                dashes.line(start, false);
            } else {
                dashes.start(start);
            }
            is_open = !is_open;
            part = (part + 1) % sizes.len();
            left = size(part);
        }
        left -= rest;
        if is_open {
            dashes.line(end, index < count && line.inside_curve[index]);
        }
    }
    true
}
