use crate::{Kind, MAX_HEIGHT, MAX_WIDTH, PAYLOAD, accepts_size, accepts_viewport};

pub const MAX_STARTUP_MESSAGE_BYTES: usize = PAYLOAD;
pub const STAGE_STEP: f64 = 128.0;
pub const STAGE_DEFAULT_MARGIN: f64 = 512.0;
pub const WINDOW_THRESHOLD: f64 = 1536.0;
pub const KEYBOARD_MODIFIER_MASK: u64 = 0x1F << 16;
pub const MAX_CLICK_COUNT: i32 = 3;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct StartupGate {
    waits_for_content: bool,
    has_operations: bool,
    task_depth: u64,
}

impl Default for StartupGate {
    fn default() -> Self {
        Self { waits_for_content: true, has_operations: false, task_depth: 0 }
    }
}

impl StartupGate {
    pub fn from_raw(waits: u8, has_ops: u8, task_depth: u64) -> Option<Self> {
        if waits > 1 || has_ops > 1 {
            return None;
        }
        Some(Self { waits_for_content: waits != 0, has_operations: has_ops != 0, task_depth })
    }

    pub fn to_raw(&self) -> (u8, u8, u64) {
        (u8::from(self.waits_for_content), u8::from(self.has_operations), self.task_depth)
    }

    pub fn waits_for_content(&self) -> bool {
        self.waits_for_content
    }

    pub fn reset(&mut self) {
        *self = Self::default();
    }

    pub fn receive(&mut self, byte_len: usize, kind: Option<&str>) {
        if !self.waits_for_content || byte_len == 0 || byte_len > MAX_STARTUP_MESSAGE_BYTES {
            return;
        }
        match kind {
            Some("beginTask") => {
                self.task_depth = self.task_depth.saturating_add(1);
            }
            Some("endTask") => {
                self.task_depth = self.task_depth.saturating_sub(1);
                if self.task_depth == 0 && self.has_operations {
                    self.waits_for_content = false;
                }
            }
            Some("ops") => {
                self.has_operations = true;
                if self.task_depth == 0 {
                    self.waits_for_content = false;
                }
            }
            Some("query") => {
                self.waits_for_content = false;
            }
            _ => {}
        }
    }
}

fn canonical_zero(v: f64) -> f64 {
    if v == 0.0 { 0.0 } else { v }
}

fn sanitize_threshold(threshold: f64) -> f64 {
    if threshold.is_finite() && threshold >= 0.0 {
        canonical_zero(threshold.min(MAX_HEIGHT))
    } else {
        WINDOW_THRESHOLD
    }
}

fn sanitize_margin(margin: f64) -> f64 {
    if margin.is_finite() && margin >= 0.0 {
        canonical_zero(margin.min(MAX_HEIGHT))
    } else {
        0.0
    }
}

pub fn stage_canvas_height(height: f64) -> f64 {
    if !height.is_finite() || height <= STAGE_STEP {
        return STAGE_STEP;
    }
    if height >= MAX_HEIGHT {
        return MAX_HEIGHT;
    }
    ((height / STAGE_STEP).ceil() * STAGE_STEP).clamp(STAGE_STEP, MAX_HEIGHT)
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StageLayout {
    pub width: f64,
    pub height: f64,
    pub canvas_width: f64,
    pub canvas_height: f64,
    pub scale: f64,
    pub top: f64,
    pub viewport: Option<(f64, f64)>,
}

impl StageLayout {
    pub fn new(width: f64, height: f64, scale: f64, window_threshold: f64, margin: f64) -> Self {
        let clamped_width = if width.is_finite() { width.clamp(1.0, MAX_WIDTH) } else { 1.0 };
        let clamped_height = if height.is_finite() { height.clamp(1.0, MAX_HEIGHT) } else { 1.0 };
        let clamped_scale = if scale.is_finite() { scale.clamp(1.0, 4.0) } else { 1.0 };
        let mut layout = Self {
            width: clamped_width,
            height: clamped_height,
            canvas_width: clamped_width,
            canvas_height: stage_canvas_height(clamped_height),
            scale: clamped_scale,
            top: 0.0,
            viewport: None,
        };
        layout.update(true, window_threshold, margin);
        layout
    }

    pub fn from_raw(
        width: f64,
        height: f64,
        canvas_width: f64,
        canvas_height: f64,
        scale: f64,
        top: f64,
        vp_top: f64,
        vp_height: f64,
        has_vp: u8,
    ) -> Option<Self> {
        if ![width, height, canvas_width, canvas_height, scale, top, vp_top, vp_height]
            .into_iter()
            .all(f64::is_finite)
        {
            return None;
        }
        if !(1.0..=MAX_WIDTH).contains(&width)
            || !(1.0..=MAX_HEIGHT).contains(&height)
            || !(1.0..=MAX_WIDTH).contains(&canvas_width)
            || !(STAGE_STEP..=MAX_HEIGHT).contains(&canvas_height)
            || !(1.0..=4.0).contains(&scale)
            || !(0.0..=MAX_HEIGHT).contains(&top)
            || has_vp > 1
        {
            return None;
        }
        let viewport = if has_vp == 0 {
            if vp_top != 0.0 || vp_height != 0.0 {
                return None;
            }
            None
        } else {
            if !(0.0..=MAX_HEIGHT).contains(&vp_top) || !(1.0..=MAX_HEIGHT).contains(&vp_height) {
                return None;
            }
            Some((canonical_zero(vp_top), vp_height))
        };
        Some(Self {
            width,
            height,
            canvas_width,
            canvas_height,
            scale,
            top: canonical_zero(top),
            viewport,
        })
    }

    pub fn to_raw(&self) -> ([f64; 8], u8) {
        let (vp_top, vp_height, has_vp) = match self.viewport {
            Some((t, h)) => (canonical_zero(t), h, 1),
            None => (0.0, 0.0, 0),
        };
        (
            [
                self.width,
                self.height,
                self.canvas_width,
                self.canvas_height,
                self.scale,
                canonical_zero(self.top),
                vp_top,
                vp_height,
            ],
            has_vp,
        )
    }

    pub fn is_windowed(&self, window_threshold: f64) -> bool {
        self.height > sanitize_threshold(window_threshold)
    }

    pub fn resize(&mut self, width: f64, height: f64, scale: f64, window_threshold: f64, margin: f64) -> bool {
        if !accepts_size(width, height, scale) {
            return false;
        }
        let next_width = width.max(1.0);
        let next_height = height.max(1.0);
        let next_scale = scale.max(1.0);
        if next_width == self.width && next_height == self.height && next_scale == self.scale {
            return false;
        }
        let rescaled = next_scale != self.scale;
        self.width = next_width;
        self.height = next_height;
        self.scale = next_scale;
        self.update(rescaled, window_threshold, margin)
    }

    pub fn set_viewport(&mut self, top: f64, height: f64, window_threshold: f64, margin: f64) -> bool {
        if !accepts_viewport(top, height) {
            return false;
        }
        let next_top = canonical_zero(top.max(0.0));
        let next_height = height.max(1.0);
        if let Some((current_top, current_height)) = self.viewport {
            if (current_top - next_top).abs() < 1.0 && (current_height - next_height).abs() < 1.0 {
                return false;
            }
        }
        self.viewport = Some((next_top, next_height));
        self.update(false, window_threshold, margin)
    }

    fn wanted_canvas_height(&self, threshold: f64, margin: f64) -> f64 {
        if self.height <= threshold {
            return stage_canvas_height(self.height);
        }
        let visible = self.viewport.map_or(threshold, |(_, h)| h);
        stage_canvas_height(self.height.min(visible + 2.0 * margin))
    }

    fn wanted_top(&self, target_canvas_height: f64, threshold: f64, margin: f64) -> f64 {
        let Some((viewport_top, viewport_height)) = self.viewport else {
            return 0.0;
        };
        if self.height <= threshold {
            return 0.0;
        }
        let limit = (self.height - target_canvas_height).max(0.0);
        let slack = margin / 4.0;
        let current = self.top.min(limit);
        let covers_above = current == 0.0 || viewport_top >= current + slack;
        let covers_below = current >= limit || viewport_top + viewport_height <= current + target_canvas_height - slack;
        if covers_above && covers_below {
            return canonical_zero(current);
        }
        canonical_zero((viewport_top - margin).floor().max(0.0).min(limit))
    }

    fn update(&mut self, force: bool, window_threshold: f64, margin: f64) -> bool {
        let threshold = sanitize_threshold(window_threshold);
        let margin = sanitize_margin(margin);
        let wanted = self.wanted_canvas_height(threshold, margin);
        let regrow = force
            || self.width != self.canvas_width
            || wanted > self.canvas_height
            || wanted < self.canvas_height - 2.0 * STAGE_STEP;
        if regrow {
            self.canvas_width = self.width;
            self.canvas_height = wanted;
        }
        self.top = self.wanted_top(self.canvas_height, threshold, margin);
        regrow
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DispatchPlan {
    pub kind: Kind,
    pub reports_state: bool,
    pub phase: u8,
    pub momentum_phase: u8,
    pub click_count: i32,
    pub modifiers: u64,
}

pub fn plan_input_dispatch(
    kind: Kind,
    x: f64,
    y: f64,
    click_count: i64,
    modifiers: u64,
    dx: f64,
    dy: f64,
    phase: u64,
    momentum_phase: u64,
) -> Option<DispatchPlan> {
    if !x.is_finite() || !y.is_finite() {
        return None;
    }
    if kind == Kind::Scroll && (!dx.is_finite() || !dy.is_finite()) {
        return None;
    }
    Some(DispatchPlan {
        kind,
        reports_state: matches!(kind, Kind::Down | Kind::Up),
        phase: phase.min(u64::from(u8::MAX)) as u8,
        momentum_phase: momentum_phase.min(u64::from(u8::MAX)) as u8,
        click_count: click_count.clamp(0, i64::from(MAX_CLICK_COUNT)) as i32,
        modifiers: modifiers & KEYBOARD_MODIFIER_MASK,
    })
}
