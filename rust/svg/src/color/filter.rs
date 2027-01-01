use super::affine::Affine;
use super::effect::Effect;
use super::film::PixelBox;
use super::paint::Reference;
use super::painter::{Painter, Part, Spot};
use super::recipe::{Recipe, Space};
use super::region::{Rect, Units};
use super::tint;
use super::tree::Tree;
use super::words::{Blend, Kind, Name};
use crate::scan::trimmed;
use path_raster::{Point, Rule};
use std::collections::HashSet;
use std::rc::Rc;

const MOST_LAYER: f64 = 6_291_456.0;
const MOST_SIDE: f64 = 8192.0;

enum Spec<'a> {
    Svg(usize),
    Function(Vec<u8>, &'a [u8]),
}

impl<'a> Spec<'a> {
    fn is_only_a_lost_link(text: &'a [u8], tree: &Tree) -> bool {
        let text = trimmed(text).1;
        let is_a_link = text.get(..4).is_some_and(|start| start.eq_ignore_ascii_case(b"url("));
        is_a_link
            && text.iter().position(|&byte| byte == b')') == Some(text.len() - 1)
            && Self::read(text, tree).is_none()
    }

    fn read(text: &'a [u8], tree: &Tree) -> Option<Vec<Self>> {
        let mut rest = trimmed(text).1;
        let mut specs = Vec::new();
        while !rest.is_empty() {
            if specs.len() == 64 {
                return None;
            }
            let open = rest.iter().position(|&byte| byte == b'(')?;
            let mut depth = 0;
            let close = rest[open..].iter().position(|&byte| {
                if byte == b'(' {
                    depth += 1;
                }
                if byte == b')' {
                    depth -= 1;
                }
                depth == 0
            })? + open;
            let name = &rest[..open.min(16)];
            if name.eq_ignore_ascii_case(b"url") {
                if let Some(target) = Reference::parse(tree, &rest[..=close])
                    .and_then(|link| link.target)
                    .filter(|&index| tree.elements()[index].kind == Kind::Filter)
                {
                    specs.push(Self::Svg(target));
                }
            } else {
                specs.push(Self::Function(name.to_ascii_lowercase(), trimmed(&rest[open + 1..close]).1));
            }
            rest = trimmed(&rest[close + 1..]).1;
        }
        (!specs.is_empty()).then_some(specs)
    }
}

struct Layer {
    area: PixelBox,
    source: Affine,
    window: Affine,
    device: Affine,
    recipes: Vec<Vec<Effect>>,
}

enum Filter {
    Empty,
    Layer(Box<Layer>),
}

struct Pictured {
    filter: usize,
    above: (usize, usize),
    below: (usize, usize),
    join: Option<Blend>,
}

struct Plan {
    steps: Vec<Effect>,
    region: Option<PixelBox>,
}

impl<'a> Painter<'a> {
    #[inline(never)]
    pub(super) fn paint_filter(&mut self, part: &mut Part<'a>) {
        let Some(span) = part.spot.look.own.filter else {
            return;
        };
        self.kept.paints_aside = true;
        let text = self.tree.text(span);
        if Spec::is_only_a_lost_link(text, self.tree) {
            self.paint_all(part);
            return;
        }
        if let Some(pictured) = self.pictured(text) {
            self.paint_pictured(part, &pictured);
            return;
        }
        for small in [false, true] {
            if !self.canvas.budget.has_effects() {
                break;
            }
            let mut started = false;
            let done = self.attempt(|painter| {
                if !painter.canvas.budget.allows(text.len() / 4) {
                    return None;
                }
                let specs = Spec::read(text, painter.tree)?;
                let Filter::Layer(layer) = painter.filter_layer(&specs, &part.spot, small)? else {
                    return Some(());
                };
                if painter.canvas.is_probe {
                    return painter.probe_filter_source(part, layer.area, layer.source, layer.window);
                }
                let mut film = painter.filter_source(part, layer.area, layer.source, layer.window)?;
                for steps in layer.recipes {
                    if steps.is_empty() {
                        return Some(());
                    }
                    film = Effect::develop(&steps, film, &mut painter.canvas.budget)?;
                }
                painter.place_filter(&film, layer.device, &part.spot, &mut started)
            });
            if done.is_some() {
                return;
            }
            if started {
                break;
            }
        }
        if self.leaves_out_filters {
            self.canvas.budget.leave_out();
        } else {
            self.paint_all(part);
        }
    }

    fn pictured(&mut self, text: &[u8]) -> Option<Pictured> {
        let tree = self.tree;
        if !self.canvas.budget.allows(text.len() / 4) {
            return None;
        }
        let [Spec::Svg(filter)] = Spec::read(text, tree)?[..] else {
            return None;
        };
        let attribute = |index, name| tree.attribute(index, name);
        if attribute(filter, Name::PrimitiveUnits).is_some_and(|units| !units.eq_ignore_ascii_case(b"userSpaceOnUse")) {
            return None;
        }
        let mut children = tree.children(filter);
        let (first, second, join) = (children.next()?, children.next()?, children.next()?);
        if children.next().is_some() {
            return None;
        }
        let picture = |input| {
            let named = |&image: &usize| {
                tree.elements()[image].kind == Kind::EffectImage && attribute(image, Name::Result) == Some(input)
            };
            let image = [second, first].into_iter().find(named)?;
            let is_moved = |name| attribute(image, name).is_some_and(|value| value != b"0");
            let target = tree.link(image).filter(|_| !is_moved(Name::X) && !is_moved(Name::Y))?;
            tree.elements()[target].kind.is_drawn().then_some((image, target))
        };
        let above = picture(attribute(join, Name::In)?)?;
        let below = picture(attribute(join, Name::In2)?)?;
        let space = attribute(join, Name::ColorInterpolationFilters)?;
        if !space.eq_ignore_ascii_case(b"sRGB") {
            return None;
        }
        let join = match tree.elements()[join].kind {
            Kind::Blend => {
                let mode = attribute(join, Name::Mode).unwrap_or(b"normal");
                Some(Blend::of(tint::lowercased(mode).as_bytes())?)
            }
            Kind::Composite => match attribute(join, Name::Operator).unwrap_or(b"over") {
                b"over" => Some(Blend::Normal),
                b"arithmetic" => {
                    let factor = |name| {
                        attribute(join, name)
                            .map_or(Some(0.0), |value| std::str::from_utf8(value).ok()?.trim().parse::<f32>().ok())
                    };
                    let factors = [Name::K1, Name::K2, Name::K3, Name::K4].map(factor);
                    if factors != [Some(0.0), Some(1.0), Some(1.0), Some(0.0)] {
                        return None;
                    }
                    None
                }
                _ => return None,
            },
            _ => return None,
        };
        Some(Pictured { filter, above, below, join })
    }

    fn paint_pictured(&mut self, part: &mut Part<'a>, pictured: &Pictured) {
        self.kept.paints_aside = true;
        if !self.cut_window(part) {
            return;
        }
        let Some(region) = self.filter_region(pictured.filter, &part.spot) else {
            return;
        };
        part.spot.window = Some(region.corners().map(|corner| part.spot.matrix.point(corner)));
        if !self.cut_window(part) {
            return;
        }
        self.attempt(|painter| {
            painter.canvas.begin().then_some(())?;
            painter.paint_apart(pictured.below, &part.spot, region);
            painter.canvas.begin().then_some(())?;
            painter.paint_apart(pictured.above, &part.spot, region);
            match pictured.join {
                Some(blend) => painter.canvas.end(1.0, None, blend, true),
                None => painter.canvas.end_added(),
            }
            painter.canvas.end(part.spot.opacity, part.spot.veil.as_deref(), Blend::Normal, true);
            Some(())
        });
    }

    fn paint_apart(&mut self, (image, target): (usize, usize), user: &Spot<'a>, region: Rect) {
        if self.path_contains(user, target) {
            return;
        }
        let look = self.inherited(target);
        let mut spot = Spot::new(look, user.matrix, user.view);
        spot.depth = user.depth;
        let units = Units { is_box: false, bounds: Rect::EMPTY, view: user.view, font_size: user.look.font_size };
        let area = units.rect(region, |name| self.tree.attribute(image, name));
        if (0..2).any(|axis| area.low[axis] > region.low[axis] || area.high[axis] < region.high[axis]) {
            self.pieces.clear();
            self.pieces.push(area.corners().map(|corner| user.matrix.point(corner)));
            let Some(veil) = self.veil(Rule::NonZero, None) else {
                return;
            };
            spot.veil = Some(Rc::new(veil));
        }
        self.paint(target, &spot);
        self.path.truncate(user.depth);
    }

    fn filter_region(&mut self, index: usize, spot: &Spot<'a>) -> Option<Rect> {
        let tree = self.tree;
        let attr = |name| tree.attribute(index, name);
        let is_box = !attr(Name::FilterUnits).is_some_and(|text| text.eq_ignore_ascii_case(b"userSpaceOnUse"));
        let bounds = if is_box { self.box_of(spot)?.into() } else { Rect::EMPTY };
        if !self.canvas.budget.allows(tree.elements()[index].cost as usize) {
            return None;
        }
        let units = Units { is_box, bounds, view: spot.view, font_size: spot.look.font_size };
        let size = if is_box { bounds.size() } else { spot.view.map(f64::from) };
        let low = [0, 1].map(|i| bounds.low[i] - size[i] * 0.1);
        let high = [0, 1].map(|i| low[i] + size[i] * 1.2);
        let region = units.rect(Rect { low, high }, attr);
        (!region.is_empty()).then_some(region)
    }

    #[inline(never)]
    fn filter_layer(&mut self, specs: &[Spec], spot: &Spot<'a>, small: bool) -> Option<Filter> {
        let mut local = spot.clone();
        local.matrix = Affine::IDENTITY;
        self.layer = spot.matrix;
        let painted = self.filter_bounds(&local);
        let matrix = spot.matrix;
        let straight = matrix.across[1] == 0.0 && matrix.down[0] == 0.0;
        let length = |[x, y]: Point| (x * x + y * y).sqrt();
        let mut scale =
            if straight { [matrix.across[0], matrix.down[1]] } else { [matrix.across, matrix.down].map(length) };
        let mut origin = if straight { matrix.origin } else { [0.0; 2] };
        let most = if small { MOST_LAYER / 4.0 } else { MOST_LAYER };
        let mut most_blur = if small { 266.0 } else { 532.0 };
        if small {
            (scale, origin) = (scale.map(|value| value / 2.0), origin.map(|value| value / 2.0));
        }
        for _ in 0..8 {
            let affine = scaled(scale, origin);
            let Some(back) = affine.inverse() else {
                return Some(Filter::Empty);
            };
            let device = back.followed_by(&matrix);
            let Some(back) = device.inverse() else {
                return Some(Filter::Empty);
            };
            let view = Rect::around(self.canvas.corners().map(|point| back.point(point)));
            let visible = PixelBox::from(Rect {
                low: view.low.map(|value| (value + 0.001).floor()),
                high: view.high.map(|value| (value - 0.001).ceil()),
            });
            let mut space =
                Space { scale, origin, room: PixelBox { low: [-100_000_000; 2], high: [100_000_000; 2] }, most_blur };
            let Some(draft) = self.filter_recipes(specs, spot, space)? else {
                return Some(Filter::Empty);
            };
            let reach = draft.iter().flat_map(|plan| &plan.steps).try_fold([0.0; 2], |total, effect| {
                let next = effect.reach()?;
                Some([0, 1].map(|i| total[i] + next[i]))
            });
            let room = if let Some(reach) = reach {
                visible.grown(reach)
            } else {
                draft.iter().filter_map(|plan| plan.region).fold(visible, PixelBox::union)
            };
            let first = draft.first()?.region.map_or(room, |region| region.clamped(room));
            if first.is_empty() {
                return Some(Filter::Empty);
            }
            let ink = painted.map(|rect| {
                let frame = space.rect(rect);
                PixelBox::from(Rect {
                    low: frame.low.map(|value| value.floor() - 1.0),
                    high: frame.high.map(|value| value.ceil() + 1.0),
                })
                .clamped(first.grown(reach.unwrap_or([0.0; 2])))
                .clamped(room)
            });
            let area = ink.filter(|ink| !ink.is_empty()).unwrap_or_else(|| first.first());
            let whole = draft.iter().fold(area, |known, plan| {
                let grown =
                    if plan.steps.iter().any(Effect::fills) { room } else { area.grown(reach.unwrap_or([0.0; 2])) };
                known.union(grown.clamped(plan.region.unwrap_or(room)))
            });
            let [width, height] = whole.size().map(|side| side as f64);
            let fit = 1.0_f64.min((most / (width * height)).sqrt()).min(MOST_SIDE / width).min(MOST_SIDE / height);
            if fit < 1.0 {
                scale = scale.map(|value| value * fit * 0.95);
                origin = origin.map(|value| value * fit * 0.95);
                most_blur = most_blur * fit * 0.95;
                if most_blur < 8.0 {
                    return None;
                }
                continue;
            }
            space.room = room;
            let Some(recipes) = self.filter_recipes(specs, spot, space)? else {
                return Some(Filter::Empty);
            };
            let zero = area.low.map(f64::from);
            let source = scaled(scale, [0, 1].map(|i| origin[i] - zero[i]));
            let window = back.followed_by(&scaled([1.0; 2], zero.map(|side| -side)));
            let recipes = recipes.into_iter().map(|plan| plan.steps).collect();
            return Some(Filter::Layer(Box::new(Layer { area, source, window, device, recipes })));
        }
        None
    }

    fn filter_recipes(&mut self, specs: &[Spec], spot: &Spot<'a>, space: Space) -> Option<Option<Vec<Plan>>> {
        let mut plans = Vec::with_capacity(specs.len());
        let tree = self.tree;
        for spec in specs {
            let (mut recipe, region) = match spec {
                Spec::Function(name, values) => {
                    let units =
                        Units { is_box: false, bounds: Rect::EMPTY, view: spot.view, font_size: spot.look.font_size };
                    let mut recipe = Recipe::new(units, None, space);
                    if !self.canvas.budget.allows(16 + values.len() / 4)
                        || !recipe.function(name, values, spot.look.color)
                    {
                        return None;
                    }
                    (recipe, None)
                }
                Spec::Svg(index) => {
                    let index = *index;
                    let attr = |name| tree.attribute(index, name);
                    let Some(region) = self.filter_region(index, spot) else {
                        return Some(None);
                    };
                    let units =
                        |is_box, bounds| Units { is_box, bounds, view: spot.view, font_size: spot.look.font_size };
                    let is_box =
                        attr(Name::PrimitiveUnits).is_some_and(|text| text.eq_ignore_ascii_case(b"objectBoundingBox"));
                    let bounds = if is_box {
                        let Some(bounds) = self.box_of(spot) else {
                            return Some(None);
                        };
                        bounds.into()
                    } else {
                        Rect::EMPTY
                    };
                    if !self.canvas.budget.allows(tree.children(index).count()) {
                        return Some(None);
                    }
                    if *self.image_only.entry(index).or_insert_with(|| reads_only_images(tree, index)) {
                        return Some(None);
                    }
                    let mut recipe = Recipe::new(units(is_box, bounds), Some(region), space);
                    let mut base = self.inherited(index);
                    self.read(index, &mut base);
                    for child in tree.children(index) {
                        let budget = &mut self.canvas.budget;
                        if !budget.allows(64) {
                            return Some(None);
                        }
                        let Some(declarations) = tree.declarations(child, |cost| budget.allows(cost)) else {
                            return Some(None);
                        };
                        let cost = tree
                            .children(child)
                            .chain(std::iter::once(child))
                            .map(|child| tree.elements()[child].cost as usize * 8)
                            .sum();
                        if !budget.allows(cost) {
                            return Some(None);
                        }
                        let mut look = base.clone();
                        look.read(tree, &declarations, [0.0; 2]);
                        if !recipe.element(tree, child, &look) {
                            return None;
                        }
                    }
                    let region = recipe.region();
                    (recipe, Some(region))
                }
            };
            plans.push(Plan { steps: std::mem::take(&mut recipe.steps), region });
        }
        Some(Some(plans))
    }
}

fn reads_only_images(tree: &Tree, filter: usize) -> bool {
    let mut images = HashSet::new();
    let mut is_joined = false;
    for child in tree.children(filter) {
        match tree.elements()[child].kind {
            Kind::EffectImage => images.extend(tree.attribute(child, Name::Result)),
            Kind::Blend | Kind::Composite => {
                let loaded = |name| tree.attribute(child, name).is_some_and(|input| images.contains(input));
                if !loaded(Name::In) || !loaded(Name::In2) {
                    return false;
                }
                is_joined = true;
            }
            _ => return false,
        }
    }
    is_joined
}

fn scaled([x, y]: Point, origin: Point) -> Affine {
    Affine { across: [x, 0.0], down: [0.0, y], origin }
}
