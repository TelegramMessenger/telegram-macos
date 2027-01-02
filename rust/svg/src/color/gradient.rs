use super::affine::Affine;
use super::budget::Mode;
use super::look::{Look, origin};
use super::marker::Source;
use super::painter::{DEPTH, Painter};
use super::shade::{Form, Ramp, Shade, Spread, Stop};
use super::tint::{self, fraction};
use super::tree::Tree;
use super::words::{Kind, Name};
use crate::matrix::Matrix;
use crate::number::{Reach, larger, pixels, starts_number};
use crate::scan::byte;
use std::rc::Rc;

const WORK_OF_A_STOP: usize = 16;

pub(super) struct KeptStops {
    stops: Rc<[Stop]>,
    mode: Mode,
    spent: [u128; 3],
}

fn is_gradient(tree: &Tree, index: usize) -> bool {
    matches!(tree.elements()[index].kind, Kind::LinearGradient | Kind::RadialGradient)
}

impl<'a> Painter<'a> {
    pub(super) fn shade(&mut self, source: &Source<'a, '_>, opacity: f32) -> Option<Shade> {
        let Source { paint, spot, .. } = source;
        let tree = self.tree;
        let length = paint.server.map_or(0, |server| server.length);
        if !self.canvas.budget.allows(length / 4) {
            return None;
        }
        let plain = paint.tint(spot.look.color).map(|tint| Shade::solid(tint, opacity));
        let target = paint.server.and_then(|server| server.target);
        let Some(target) = target.filter(|&target| is_gradient(tree, target)) else {
            return plain;
        };
        let mut chain = vec![target];
        while chain.len() < DEPTH
            && let Some(next) = tree.link(chain[chain.len() - 1])
            && is_gradient(tree, next)
            && !chain.contains(&next)
        {
            chain.push(next);
        }
        if !self.canvas.budget.allows(chain.iter().map(|&index| tree.elements()[index].cost as usize).sum()) {
            return None;
        }
        let mut stops = self.stops(&chain);
        let last = stops.last()?.tint;
        let value = |name| chain.iter().find_map(|&index| tree.attribute(index, name));
        let is = |name, word: &[u8]| value(name).is_some_and(|value| value.eq_ignore_ascii_case(word));
        let is_box = !is(Name::GradientUnits, b"userSpaceOnUse");
        let view = if is_box { [1.0; 2] } else { spot.view };
        let origin = value(Name::TransformOrigin).and_then(|text| origin(text, spot.look.font_size, view));
        let parse = |text| {
            let matrix = Matrix::of_a_paint(text, spot.look.font_size, view);
            Affine::from(matrix.around(origin.unwrap_or_default()))
        };
        let mut matrix = value(Name::GradientTransform).map_or(Affine::IDENTITY, parse);
        if is_box {
            let bounds = source.bounds(self).unwrap_or_default();
            if !(bounds.right > bounds.left && bounds.bottom > bounds.top) {
                return plain;
            }
            matrix = matrix.followed_by(&bounds.into());
        }
        matrix = matrix.followed_by(&spot.matrix);
        let length = |name, standard: f32, whole: f32| {
            let value = value(name).filter(|value| starts_number(byte(value, 0)));
            let length = value.map(|value| pixels(value, spot.look.font_size, Reach::of(whole)));
            f64::from(length.unwrap_or(standard * whole))
        };
        let spread = if is(Name::SpreadMethod, b"reflect") {
            Spread::Reflect
        } else if is(Name::SpreadMethod, b"repeat") {
            Spread::Repeat
        } else {
            Spread::Pad
        };
        let is_flat;
        let form = if tree.elements()[target].kind == Kind::LinearGradient {
            let from = [length(Name::X1, 0.0, view[0]), length(Name::Y1, 0.0, view[1])];
            let to = [length(Name::X2, 1.0, view[0]), length(Name::Y2, 0.0, view[1])];
            is_flat = from == to;
            Form::Linear { from, to }
        } else {
            let diagonal = ((view[0] * view[0] + view[1] * view[1]) / 2.0).sqrt();
            let center = [length(Name::Cx, 0.5, view[0]), length(Name::Cy, 0.5, view[1])];
            let radius = length(Name::R, 0.5, diagonal);
            let focus = [
                if value(Name::Fx).is_none() { center[0] } else { length(Name::Fx, 0.0, view[0]) },
                if value(Name::Fy).is_none() { center[1] } else { length(Name::Fy, 0.0, view[1]) },
            ];
            if radius.is_nan() || radius < 0.0 {
                return None;
            }
            let mut focus_radius = larger(0.0, length(Name::Fr, 0.0, diagonal));
            if focus == center && focus_radius == radius && spread == Spread::Pad {
                let first = stops[0].tint;
                stops = [(0.0, first), (1.0, first), (1.0, last)].map(|(offset, tint)| Stop { offset, tint }).into();
                focus_radius = 0.0;
            }
            is_flat = radius == 0.0;
            Form::Radial { center, radius, focus, focus_radius }
        };
        if is_flat || stops.len() == 1 {
            return Some(Shade::solid(last, opacity));
        }
        Ramp::new(form, stops, spread, opacity, &matrix).map(Shade::Ramp)
    }

    fn stops(&mut self, chain: &[usize]) -> Rc<[Stop]> {
        let tree = self.tree;
        let is_stop = |&child: &usize| tree.elements()[child].kind == Kind::Stop;
        if !self.canvas.budget.allows(chain.iter().map(|&index| tree.children(index).count()).sum()) {
            return Rc::default();
        }
        let Some(&owner) = chain.iter().find(|&&index| tree.children(index).any(|child| is_stop(&child))) else {
            return Rc::default();
        };
        let mode = self.canvas.budget.mode();
        if let Some(kept) = self.stops.get(&owner).filter(|kept| kept.mode == mode)
            && self.canvas.budget.spend_again(kept.spent)
        {
            return Rc::clone(&kept.stops);
        }
        let before = self.canvas.budget.state();
        let stops: Rc<[Stop]> = self.read_stops(owner).into();
        if let Some(spent) = self.canvas.budget.spent_since(before) {
            self.stops.insert(owner, KeptStops { stops: Rc::clone(&stops), mode, spent });
        }
        stops
    }

    fn read_stops(&mut self, owner: usize) -> Vec<Stop> {
        let tree = self.tree;
        let is_stop = |&child: &usize| tree.elements()[child].kind == Kind::Stop;
        let mut base = self.inherited(owner);
        self.read(owner, &mut base);
        let mut stops = Vec::new();
        let mut offset = 0.0;
        for child in tree.children(owner).filter(is_stop) {
            let budget = &mut self.canvas.budget;
            if !budget.allows(WORK_OF_A_STOP) {
                return Vec::new();
            }
            let Some(declarations) = tree.declarations(child, |cost| budget.allows(cost)) else {
                return Vec::new();
            };
            let mut look: Look = base.clone();
            look.read(tree, &declarations, [0.0; 2]);
            let mut tint = look.own.stop_color.tint(look.color).unwrap_or(tint::CLEAR);
            tint[3] *= look.own.stop_opacity;
            let share = tree.attribute(child, Name::Offset).and_then(fraction).unwrap_or(0.0);
            offset = larger(offset, f64::from(share));
            stops.push(Stop { offset, tint });
        }
        stops
    }
}
