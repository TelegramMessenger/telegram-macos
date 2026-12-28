#![forbid(unsafe_code)]

mod arrange;

pub const MOST_MONITORS: usize = 64;
pub const SCALES: std::ops::RangeInclusive<f64> = 0.25..=16.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

#[derive(Clone, Copy, Debug)]
pub struct Monitor<'a> {
    pub identifier: &'a str,
    pub bounds: Rect,
    pub work_area: Option<Rect>,
    pub scale: f64,
    pub refresh_rate: f64,
    pub is_primary: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Screen {
    /// Where the monitor stood in the list that was given.
    pub source: usize,
    pub id: u32,
    pub frame: Frame,
    pub visible: Frame,
    pub scale: f64,
    pub frames_per_second: u32,
}

pub struct Layout {
    screens: Vec<Screen>,
    bounds: Vec<Rect>,
}

impl Rect {
    pub(crate) fn width(self) -> i64 {
        (i64::from(self.right) - i64::from(self.left)).max(0)
    }

    pub(crate) fn height(self) -> i64 {
        (i64::from(self.bottom) - i64::from(self.top)).max(0)
    }

    pub(crate) fn is_empty(self) -> bool {
        self.width() == 0 || self.height() == 0
    }

    pub(crate) fn intersection(self, other: Self) -> Self {
        Self {
            left: self.left.max(other.left),
            top: self.top.max(other.top),
            right: self.right.min(other.right),
            bottom: self.bottom.min(other.bottom),
        }
    }

    pub(crate) fn contains(self, x: i32, y: i32) -> bool {
        x >= self.left && x < self.right && y >= self.top && y < self.bottom
    }
}

fn place(rect: Rect, on: Rect, scale: f64, origin: (f64, f64), top: f64) -> Frame {
    let left = (i64::from(rect.left) - i64::from(on.left)) as f64;
    let bottom = (i64::from(rect.bottom) - i64::from(on.top)) as f64;
    Frame {
        x: origin.0 + left / scale,
        y: top - (origin.1 + bottom / scale),
        width: rect.width() as f64 / scale,
        height: rect.height() as f64 / scale,
    }
}

impl Layout {
    /// `None` when there are more than [`MOST_MONITORS`], an identifier isn't ASCII, a scale is outside [`SCALES`]
    /// or the frames can't be pushed apart.
    pub fn new(monitors: &[Monitor]) -> Option<Self> {
        let is_known = |monitor: &Monitor| monitor.identifier.is_ascii() && SCALES.contains(&monitor.scale);
        if monitors.len() > MOST_MONITORS || !monitors.iter().all(is_known) {
            return None;
        }
        let ordered = arrange::ordered(monitors);
        let monitors: Vec<Monitor> = ordered.iter().map(|&at| monitors[at]).collect();
        let arranged;
        let origins: &[(f64, f64)] = if monitors.len() == 1 {
            &[(0.0, 0.0)]
        } else {
            arranged = arrange::separated(&arrange::origins(&monitors), &monitors)?;
            &arranged
        };
        let top = monitors.first().map_or(0.0, |first| first.bounds.height() as f64 / first.scale);
        let ids = arrange::ids(&monitors);
        let screens = monitors
            .iter()
            .enumerate()
            .map(|(at, monitor)| {
                let area = |rect| place(rect, monitor.bounds, monitor.scale, origins[at], top);
                let work = monitor.work_area.map(|work| monitor.bounds.intersection(work));
                let rate = monitor.refresh_rate;
                Screen {
                    source: ordered[at],
                    id: ids[at],
                    frame: area(monitor.bounds),
                    visible: area(work.filter(|work| !work.is_empty()).unwrap_or(monitor.bounds)),
                    scale: monitor.scale,
                    frames_per_second: if rate.is_finite() && rate > 1.0 {
                        rate.min(1000.0).round() as u32
                    } else {
                        60
                    },
                }
            })
            .collect();
        Some(Self { screens, bounds: monitors.iter().map(|monitor| monitor.bounds).collect() })
    }

    /// The screens, the primary one first.
    pub fn screens(&self) -> &[Screen] {
        &self.screens
    }

    /// The screen that holds most of the window, or for an empty window the one that holds its corner.
    pub fn screen_of(&self, window: Rect) -> Option<usize> {
        if window.is_empty() {
            return self.bounds.iter().position(|bounds| bounds.contains(window.left, window.top));
        }
        let mut best = None;
        let mut most = 0.0;
        for (at, bounds) in self.bounds.iter().enumerate() {
            let overlap = bounds.intersection(window);
            let area = overlap.width() as f64 * overlap.height() as f64;
            if area > most {
                (best, most) = (Some(at), area);
            }
            if overlap == window {
                break;
            }
        }
        best
    }

    /// The window in points, with y up.
    pub fn frame_of(&self, window: Rect) -> Option<Frame> {
        let at = self.screen_of(window)?;
        let screen = self.screens[at].frame;
        let origin = (screen.x, 0.0);
        Some(place(window, self.bounds[at], self.screens[at].scale, origin, screen.y + screen.height))
    }

    /// The point of the pixel, or of the nearest pixel of a monitor, when it lies between them.
    pub fn location(&self, x: i32, y: i32) -> Option<(f64, f64)> {
        let mut best: Option<(f64, i32, i32)> = None;
        for bounds in &self.bounds {
            let across = x.max(bounds.left).min(bounds.right - 1);
            let down = y.max(bounds.top).min(bounds.bottom - 1);
            if across == x && down == y {
                best = Some((0.0, x, y));
                break;
            }
            let apart = (i64::from(across) - i64::from(x)) as f64;
            let distance = apart.hypot((i64::from(down) - i64::from(y)) as f64);
            if best.is_none_or(|(least, _, _)| distance < least) {
                best = Some((distance, across, down));
            }
        }
        let (_, across, down) = best?;
        let frame = self.frame_of(Rect { left: across, top: down, right: across, bottom: down })?;
        Some((frame.x, frame.y))
    }
}
