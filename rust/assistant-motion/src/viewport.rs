use crate::geometry::{larger, smaller};
use crate::{Point, Rect};

const DUCK_REACH: f64 = 78.0;
const SOAP_REACH: f64 = 116.0;
const PANEL_MARGIN: f64 = 40.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Viewport {
    pub space: Rect,
    pub bubble_center: Point,
    pub soap: bool,
    pub panel: Option<Rect>,
    pub animating: bool,
}

impl Viewport {
    pub fn rect(&self) -> Rect {
        let space = self.space;
        if self.animating || space.is_empty() {
            return space;
        }
        let reach = if self.soap { larger(DUCK_REACH, SOAP_REACH) } else { DUCK_REACH };
        let center = self.bubble_center;
        let mut rect = Rect::new(center.x - reach, center.y - reach, reach * 2.0, reach * 2.0);
        if let Some(panel) = self.panel.filter(|panel| !panel.is_empty()) {
            rect = rect.union(panel.inset(-PANEL_MARGIN));
        }
        let (min_x, max_x) = (larger(rect.x, space.x), smaller(rect.max_x(), space.max_x()));
        let (min_y, max_y) = (larger(rect.y, space.y), smaller(rect.max_y(), space.max_y()));
        if !(min_x < max_x && min_y < max_y) {
            return space;
        }
        let clipped = Rect::new(min_x, min_y, max_x - min_x, max_y - min_y);
        let (left, top) = (min_x.floor(), min_y.floor());
        Rect::new(left, top, clipped.max_x().ceil() - left, clipped.max_y().ceil() - top)
    }
}

pub fn screen_frame(local: Rect, space: Rect, flipped: bool) -> Rect {
    let y = if flipped { space.max_y() - local.max_y() } else { space.y + local.y };
    Rect::new(space.x + local.x, y, local.width, local.height)
}
