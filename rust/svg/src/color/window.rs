use super::canvas::Area;
use super::painter::{Painter, Spot};
use super::words::Kind;

const MOST_WORK: usize = 1 << 10;
const MARGIN: f64 = 2.0;
const LEAST_MITER: f64 = 1.5;

struct Reach {
    low: [f64; 2],
    high: [f64; 2],
    left: usize,
}

impl<'a> Painter<'a> {
    pub(super) fn narrow(&mut self, spot: &Spot<'a>) {
        let own = &spot.look.own;
        let is_cut = spot.window.is_some() || own.clip.is_some() || own.clip_shape.is_some() || own.mask.is_some();
        if is_cut && let Some(window) = self.window(spot) {
            self.canvas.window = self.canvas.window.within(window);
        }
    }

    fn window(&mut self, spot: &Spot<'a>) -> Option<Area> {
        let (before, asked) = (self.canvas.budget.state(), self.kept.count());
        let mut reach = Reach { low: [f64::INFINITY; 2], high: [f64::NEG_INFINITY; 2], left: MOST_WORK };
        let is_known = self.add_reach(spot, &mut reach);
        self.kept.forget(asked);
        let is_whole = self.canvas.budget.undo(before);
        is_known.filter(|_| is_whole)?;
        Some(Area::around(reach.low.map(|side| side - MARGIN), reach.high.map(|side| side + MARGIN)))
    }

    fn add_reach(&mut self, spot: &Spot<'a>, reach: &mut Reach) -> Option<()> {
        let index = self.path[spot.depth - 1];
        let element = &self.tree.elements()[index];
        reach.left = reach.left.checked_sub(16 + element.cost as usize)?;
        if spot.look.own.filter.is_some() || element.kind == Kind::Image || element.kind.is_text() {
            return None;
        }
        if !element.kind.is_shape() {
            for child in self.children(spot) {
                if let Some(spot) = self.enter(child, spot) {
                    self.add_reach(&spot, reach)?;
                }
            }
            return Some(());
        }
        let look = &spot.look;
        if look.markers.iter().any(Option::is_some) {
            return None;
        }
        self.trace(spot, false);
        let sides = spot.matrix.across.iter().chain(&spot.matrix.down).fold(0.0, |sum, side| sum + side.abs());
        let stroke = if look.stroke.is_some() { f64::from(look.width).max(0.0) / 2.0 } else { 0.0 };
        let spread = if look.own.keeps_stroke_width { self.pixel } else { sides };
        let far = stroke * f64::from(look.miter_limit).max(LEAST_MITER) * spread;
        for point in self.outline.points.as_chunks::<2>().0 {
            let point = spot.matrix.point(point.map(f64::from));
            if !point.iter().all(|side| (side.abs() + far).is_finite()) {
                return None;
            }
            for ((low, high), side) in reach.low.iter_mut().zip(reach.high.iter_mut()).zip(point) {
                *low = low.min(side - far);
                *high = high.max(side + far);
            }
        }
        Some(())
    }
}
