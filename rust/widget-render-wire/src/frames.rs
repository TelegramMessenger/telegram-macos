pub const MAX_SLOTS: usize = 4;
pub const INITIAL_SLOTS: usize = 2;
pub const MAX_AXIS: usize = 16384;
pub const MAX_PIXELS: usize = 4096 * 16384;
pub const MAX_BYTES: usize = 256 << 20;
pub const MAX_RETAINED_BYTES: usize = 512 << 20;
pub const BGRA_PIXEL_FORMAT: u32 = 0x4247_5241;
pub const MAX_COLOR_MATRIX_ABS: f64 = 4.0;
pub const MAX_SNAPSHOT_PIXELS: i64 = 4 << 20;
pub const MAX_WIDTH: f64 = 4096.0;
pub const MAX_HEIGHT: f64 = 16384.0;

pub fn bounded_text_len(bytes: &[u8], limit: i64) -> usize {
    if limit <= 0 {
        return 0;
    }
    let limit = usize::try_from(limit).unwrap_or(usize::MAX);
    if bytes.len() <= limit {
        return bytes.len();
    }
    let mut end = limit;
    while end > 0 && (bytes[end] & 0xc0) == 0x80 {
        end -= 1;
    }
    end
}

pub fn bounded_text_window(limit: i64, start: i64, window: &[u8]) -> Option<usize> {
    if limit <= 0 {
        return Some(0);
    }
    let limit = usize::try_from(limit).ok()?;
    let start = usize::try_from(start).ok()?;
    let expected_start = limit.saturating_sub(3);
    if start != expected_start || window.len() != (limit - start) + 1 {
        return None;
    }
    let end = bounded_text_len(window, (limit - start) as i64);
    if end == 0 && start > 0 && (window[0] & 0xc0) == 0x80 {
        return None;
    }
    start.checked_add(end)
}

pub fn accepts_slot(slot: i64) -> bool {
    (0..MAX_SLOTS as i64).contains(&slot)
}

pub fn accepts_size(width: f64, height: f64, scale: f64) -> bool {
    width.is_finite()
        && height.is_finite()
        && scale.is_finite()
        && width > 0.0
        && width <= MAX_WIDTH
        && height > 0.0
        && height <= MAX_HEIGHT
        && (1.0..=4.0).contains(&scale)
}

pub fn accepts_viewport(top: f64, height: f64) -> bool {
    top.is_finite()
        && height.is_finite()
        && top > -MAX_HEIGHT
        && top <= MAX_HEIGHT
        && height > 0.0
        && height <= MAX_HEIGHT
}

pub fn acceptable_dimensions(width: usize, height: usize) -> bool {
    (1..=MAX_AXIS).contains(&width)
        && (1..=MAX_AXIS).contains(&height)
        && width <= MAX_PIXELS / height
        && width.checked_mul(4).is_some_and(|row| row <= MAX_BYTES / height)
}

pub fn acceptable_surface(width: usize, height: usize, stride: usize, allocation: usize) -> bool {
    if !(1..=MAX_AXIS).contains(&width) || !(1..=MAX_AXIS).contains(&height) || width > MAX_PIXELS / height {
        return false;
    }
    let Some(row) = width.checked_mul(4) else {
        return false;
    };
    let Some(max_stride) = row.checked_add(4096) else {
        return false;
    };
    if stride < row || stride > max_stride || stride > MAX_BYTES / height {
        return false;
    }
    let Some(used) = stride.checked_mul(height) else {
        return false;
    };
    allocation >= used && allocation <= MAX_BYTES && allocation - used <= 16384
}

pub fn acceptable_surface_descriptor(
    pixel_format: u32,
    bytes_per_element: usize,
    plane_count: usize,
    width: usize,
    height: usize,
    stride: usize,
    allocation: usize,
) -> bool {
    pixel_format == BGRA_PIXEL_FORMAT
        && bytes_per_element == 4
        && plane_count == 0
        && acceptable_surface(width, height, stride, allocation)
}

#[derive(Default, Clone, Copy, Debug, PartialEq, Eq)]
pub struct SurfaceBudgetState {
    retained: usize,
}

impl SurfaceBudgetState {
    pub const fn new() -> Self {
        Self { retained: 0 }
    }

    pub fn take(&mut self, bytes: usize) -> bool {
        if bytes == 0 || bytes > MAX_BYTES || bytes > MAX_RETAINED_BYTES - self.retained {
            return false;
        }
        self.retained += bytes;
        true
    }

    pub fn give(&mut self, bytes: usize) -> bool {
        if bytes == 0 || bytes > self.retained {
            return false;
        }
        self.retained -= bytes;
        true
    }

    pub fn retained(&self) -> usize {
        self.retained
    }
}

pub fn valid_color_matrix(values: &[f64]) -> bool {
    values.len() == 9 && values.iter().all(|v| v.is_finite() && v.abs() <= MAX_COLOR_MATRIX_ABS)
}

pub fn valid_selection_color(values: &[f64]) -> bool {
    values.len() == 4 && values.iter().all(|v| v.is_finite() && (0.0..=1.0).contains(v))
}

pub fn pixel_size(width: f64, height: f64, scale: f64) -> Option<(usize, usize)> {
    if !width.is_finite()
        || !height.is_finite()
        || !scale.is_finite()
        || width <= 0.0
        || height <= 0.0
        || !(1.0..=4.0).contains(&scale)
    {
        return None;
    }
    let pw = (width * scale).ceil();
    let ph = (height * scale).ceil();
    if !pw.is_finite()
        || !ph.is_finite()
        || !(1.0..=MAX_AXIS as f64).contains(&pw)
        || !(1.0..=MAX_AXIS as f64).contains(&ph)
    {
        return None;
    }
    let (w, h) = (pw as usize, ph as usize);
    acceptable_dimensions(w, h).then_some((w, h))
}

pub fn snapshot_rows(
    alloc_width: i64,
    alloc_height: i64,
    bytes_per_row: i64,
    shown_width: f64,
    shown_height: f64,
    top: f64,
    height: f64,
    scale: f64,
) -> Option<i64> {
    if !(shown_width > 0.0)
        || !(shown_height > 0.0)
        || top != 0.0
        || !(shown_height + 1.0 >= height)
        || alloc_width < 0
        || alloc_height <= 0
        || bytes_per_row < 0
    {
        return None;
    }
    let req = (shown_height * scale).ceil();
    if !req.is_finite() || req < 0.0 || req >= (1u64 << 63) as f64 {
        return None;
    }
    let rows = (req as i64).max(1).min(alloc_height);
    if alloc_width <= MAX_SNAPSHOT_PIXELS / rows && bytes_per_row <= (MAX_SNAPSHOT_PIXELS * 4) / rows {
        Some(rows)
    } else {
        None
    }
}

#[derive(Default, Clone, Debug, PartialEq, Eq)]
pub struct ClientFrames {
    slots: [Option<(usize, usize)>; 4],
    last: i64,
    displayed: Option<usize>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Geometry {
    pub scale: f64,
    pub top: f64,
    pub height: f64,
    pub shown: [f64; 2],
    pub surface: [f64; 2],
}

impl Geometry {
    pub fn compute(width: f64, height: f64, top: f64, pixel_width: i64, pixel_height: i64) -> Option<Self> {
        if !width.is_finite()
            || !height.is_finite()
            || !top.is_finite()
            || width < 1.0
            || height <= 0.0
            || height > MAX_HEIGHT
            || top < 0.0
            || top >= height
        {
            return None;
        }
        let scale = (pixel_width as f64 / width).clamp(1.0, 4.0);
        let surface = [pixel_width as f64 / scale, pixel_height as f64 / scale];
        let shown = [width.min(surface[0]), (height - top).min(surface[1])];
        Some(Self { scale, top, height, shown, surface })
    }
}

impl ClientFrames {
    pub fn from_raw(slots: [(i64, i64); 4], last: i64, displayed: i64) -> Self {
        let mut parsed = [None; 4];
        for (dst, (w, h)) in parsed.iter_mut().zip(slots) {
            if w > 0 && h > 0 {
                if let (Ok(w), Ok(h)) = (usize::try_from(w), usize::try_from(h)) {
                    *dst = Some((w, h));
                }
            }
        }
        let displayed = usize::try_from(displayed).ok().filter(|&s| s < MAX_SLOTS);
        Self { slots: parsed, last, displayed }
    }

    pub fn to_raw(&self) -> ([(i64, i64); 4], i64, i64) {
        let mut out = [(0, 0); 4];
        for (dst, src) in out.iter_mut().zip(self.slots) {
            if let Some((w, h)) = src {
                *dst = (w as i64, h as i64);
            }
        }
        (out, self.last, self.displayed.map_or(-1, |s| s as i64))
    }

    pub fn reset(&mut self) {
        self.slots.fill(None);
        self.displayed = None;
    }

    pub fn last_frame(&self) -> i64 {
        self.last
    }

    pub fn displayed_slot(&self) -> Option<usize> {
        self.displayed
    }

    pub fn register(&mut self, slot: usize, width: usize, height: usize, stride: usize, allocation: usize) -> bool {
        let Some(entry) = self.slots.get_mut(slot) else {
            return false;
        };
        if !acceptable_surface(width, height, stride, allocation) {
            return false;
        }
        *entry = Some((width, height));
        true
    }

    pub fn accept(
        &mut self,
        number: i64,
        slot: usize,
        width: f64,
        height: f64,
        top: f64,
        sizes: i64,
    ) -> Option<Geometry> {
        if number <= self.last || sizes < 0 || !width.is_finite() || width > MAX_WIDTH {
            return None;
        }
        let (w, h) = (*self.slots.get(slot)?)?;
        let geometry = Geometry::compute(width, height, top, w as i64, h as i64)?;
        self.last = number;
        self.displayed = Some(slot);
        Some(geometry)
    }
}
