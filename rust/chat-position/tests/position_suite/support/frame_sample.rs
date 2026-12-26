use telegram_chat_position::*;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SamplePhase {
    Frame,
    BeforeUpdate,
    AfterUpdate,
}

#[derive(Clone, Debug, PartialEq)]
pub struct RowSample {
    pub key: i64,
    pub index: usize,
    pub flags: RowFlags,
    pub layer: i64,
    pub model_top_pt: f64,
    pub presented_top_pt: f64,
    pub model_height_pt: f64,
    pub presented_height_pt: f64,
    pub realised: bool,
    pub row_residual_pt: f64,
    pub morphing: bool,
    pub opacity: f64,
}

impl RowSample {
    pub fn presented_bottom_pt(&self) -> f64 {
        self.presented_top_pt + self.presented_height_pt
    }

    pub fn model_bottom_pt(&self) -> f64 {
        self.model_top_pt + self.model_height_pt
    }

    pub fn is_moving(&self) -> bool {
        self.morphing || self.row_residual_pt != 0.0 || self.presented_height_pt != self.model_height_pt
    }

    pub fn visible_pt(&self, top: f64, bottom: f64) -> f64 {
        (self.presented_bottom_pt().min(bottom) - self.presented_top_pt.max(top)).max(0.0)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct AnchorSample {
    pub key: i64,
    pub point_pt: f64,
    pub presented_y_pt: Option<f64>,
    pub model_y_pt: Option<f64>,
    pub row_residual_pt: Option<f64>,
    pub morphing: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DepartingSample {
    pub key: i64,
    pub layer: i64,
    pub opacity: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct FrameSample {
    pub frame: isize,
    pub time: f64,
    pub phase: SamplePhase,
    pub is_visible: bool,
    pub top_pt: f64,
    pub bottom_pt: f64,
    pub pin_pt: f64,
    pub height_pt: f64,
    pub model_offset_pt: f64,
    pub presented_offset_pt: f64,
    pub bottom_slack_pt: f64,
    pub rows: Vec<RowSample>,
    pub departing: Vec<DepartingSample>,
    pub mode: ModeSummary,
    pub anchor: Option<AnchorSample>,
    pub has_input: bool,
    pub is_navigating: bool,
    pub motions: usize,
    pub blank_pt: f64,
    pub scale: i64,
    pub row_count: usize,
    pub window: WindowEdges,
    pub pages_outstanding: Vec<PageDirection>,
}

impl FrameSample {
    pub fn is_at_rest(&self) -> bool {
        self.motions == 0 && !self.has_input && !self.is_navigating
    }

    pub fn row(&self, key: i64) -> Option<&RowSample> {
        self.rows.iter().find(|r| r.key == key)
    }

    pub fn is_row_visible(&self, row: &RowSample) -> bool {
        row.visible_pt(self.top_pt, self.bottom_pt) >= 1.0 / (self.scale.max(1) as f64)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Discontinuity {
    Instant,
    Hidden,
    Teleport,
}

impl Discontinuity {
    pub fn removes_rows_without_ghost(self) -> bool {
        self != Discontinuity::Hidden
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ChangeRecord {
    pub key: i64,
    pub delta_pt: f64,
    pub location: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RenameRecord {
    pub from: i64,
    pub to: i64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct TransactionRecord {
    pub frame: isize,
    pub changes: Vec<ChangeRecord>,
    pub deleted: Vec<i64>,
    pub inserted: Vec<i64>,
    pub renamed: Vec<RenameRecord>,
    pub animated: bool,
    pub motion_duration: f64,
}

impl TransactionRecord {
    pub fn new(frame: isize, animated: bool, motion_duration: f64) -> Self {
        Self { frame, changes: Vec::new(), deleted: Vec::new(), inserted: Vec::new(), renamed: Vec::new(), animated, motion_duration }
    }
}
