use std::ops::Range;

use telegram_chat_position::*;

#[derive(Clone, Debug, PartialEq)]
pub struct WorldRow {
    pub key: i64,
    pub height_pt: f64,
    pub flags: RowFlags,
    pub order: HistoryOrder,
}

impl WorldRow {
    pub fn new(key: i64, height_pt: f64, flags: RowFlags, order: HistoryOrder) -> Self {
        Self { key, height_pt, flags, order }
    }

    pub fn spec(&self, scale: PixelScale, is_arrival: bool) -> RowSpec {
        RowSpec::new(RowKey(self.key), scale.height_px(self.height_pt), self.flags, self.order, is_arrival)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Viewport {
    pub height_pt: f64,
    pub top_pt: f64,
    pub bottom_pt: f64,
    pub rest_gap_pt: f64,
    pub top_clearance_pt: f64,
    pub scale: i64,
}

impl Default for Viewport {
    fn default() -> Self {
        Self {
            height_pt: 800.0,
            top_pt: 60.0,
            bottom_pt: 720.0,
            rest_gap_pt: 20.0,
            top_clearance_pt: 40.0,
            scale: 2,
        }
    }
}

impl Viewport {
    pub fn pixel_scale(&self) -> PixelScale {
        PixelScale::new(self.scale)
    }

    pub fn lines(&self) -> Lines {
        let s = self.pixel_scale();
        Lines::new(
            s.px(self.height_pt),
            s.px(self.top_pt),
            s.px(self.bottom_pt),
            s.px(self.rest_gap_pt),
            s.px(self.top_clearance_pt),
            s,
        )
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct World {
    pub history: Vec<WorldRow>,
    pub loaded: Range<usize>,
    pub viewport: Viewport,
}

impl World {
    pub fn new(history: Vec<WorldRow>, loaded: Option<Range<usize>>, viewport: Viewport) -> Self {
        let loaded = loaded.unwrap_or(0..history.len());
        Self { history, loaded, viewport }
    }

    pub fn w300(loaded: Option<Range<usize>>, top: Option<f64>) -> Self {
        const HEIGHTS: [f64; 10] = [44.0, 62.0, 88.0, 120.0, 36.0, 200.0, 54.0, 300.0, 72.0, 140.0];
        let mut viewport = Viewport::default();
        if let Some(t) = top {
            viewport.top_pt = t;
        }
        let history = (0..300).map(|i| Self::message(i, HEIGHTS[i % 10])).collect();
        Self::new(history, loaded, viewport)
    }

    pub fn w300d() -> Self {
        let mut rows = Vec::new();
        for (k, msg) in Self::w300(None, None).history.into_iter().enumerate() {
            if k % 12 == 0 {
                rows.push(WorldRow::new(
                    500_000 + k as i64,
                    30.0,
                    RowFlags::DATE_HEADER.union(RowFlags::NOT_ANCHORABLE),
                    HistoryOrder::new(1_700_000_000 + (k as i64) * 60, -1),
                ));
            }
            rows.push(msg);
        }
        Self::new(rows, None, Viewport::default())
    }

    pub fn w5() -> Self {
        let history = (0..5).map(|i| Self::message(i, 60.0)).collect();
        Self::new(history, None, Viewport::default())
    }

    fn message(index: usize, height: f64) -> WorldRow {
        WorldRow::new(1_000 + index as i64, height, RowFlags::EMPTY, HistoryOrder::new(1_700_000_000 + (index as i64) * 60, 0))
    }

    pub fn scale(&self) -> PixelScale {
        self.viewport.pixel_scale()
    }

    pub fn lines(&self) -> Lines {
        self.viewport.lines()
    }

    pub fn window_edges(&self) -> WindowEdges {
        WindowEdges::new(self.loaded.start == 0, self.loaded.end == self.history.len())
    }

    pub fn loaded_specs(&self) -> Vec<RowSpec> {
        let s = self.scale();
        self.history[self.loaded.clone()].iter().map(|r| r.spec(s, false)).collect()
    }
}
