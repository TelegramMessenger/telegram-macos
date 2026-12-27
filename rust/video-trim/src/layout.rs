use super::{Drag, Timeline};
use std::fmt::Write;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

pub struct Layout {
    pub strip: Rect,
    pub frame: Rect,
    pub left_handle: Rect,
    pub right_handle: Rect,
    pub shows_frame: bool,
    pub curtain_left_width: f64,
    pub curtain_right_x: f64,
    pub curtain_right_width: f64,
    pub left_grip_x: f64,
    pub right_grip_x: f64,
    pub grip_y: f64,
    pub path: String,
    pub color: &'static str,
}

pub struct Thumbnails {
    pub width: f64,
    pub height: f64,
    pub pixel_width: f64,
    pub pixel_height: f64,
    pub count: usize,
}

pub fn mapped_run(time: f64, end: f64, offset: f64, lower: f64, upper: f64) -> (f64, f64, f64) {
    let map = |t: f64| upper.min(lower.max(t - offset + lower));
    (map(time), map(end), (offset - time).max(0.))
}

fn share(value: f64) -> f64 {
    if value.is_nan() {
        0.
    } else {
        value.clamp(0., 1.)
    }
}

impl Timeline {
    pub fn thumbnails(&self, width: f64, height: f64, scale: f64) -> Option<Thumbnails> {
        let strip = self.width.max(1.);
        if !strip.is_finite()
            || strip <= 1.
            || !width.is_finite()
            || !height.is_finite()
            || width <= 0.
            || height <= 0.
        {
            return None;
        }
        let width = (40. * (width / height).max(0.5)).max(strip / 64.).ceil();
        let pixel_width = width * scale;
        let pixel_height = 40. * scale;
        let count = (strip / width).ceil() as usize;
        (pixel_width > 0.
            && pixel_width <= 4096.
            && pixel_height > 0.
            && pixel_height <= 4096.
            && (1..=64).contains(&count))
        .then_some(Thumbnails {
            width,
            height: 40.,
            pixel_width,
            pixel_height,
            count,
        })
    }

    pub(super) fn track_width(&self) -> f64 {
        (self.width - 24.).max(0.)
    }

    pub fn x(&self, time: f64) -> f64 {
        if self.duration > 0. {
            12. + self.track_width() * share(time / self.duration)
        } else {
            12.
        }
    }

    pub fn value(&self, x: f64) -> f64 {
        let w = self.track_width();
        if w > 0. {
            share((x - 12.) / w) * self.duration
        } else {
            0.
        }
    }

    fn active(&self) -> bool {
        matches!(
            self.drag,
            Some(Drag::Left(_) | Drag::Right(_) | Drag::Range(..))
        )
    }

    pub fn playhead(&self, time: f64, adjoining: Option<Rect>) -> (Rect, bool) {
        let px = self.x(self.end).min(
            self.x(self.start)
                .max(self.x(self.end.min(self.start.max(time)))),
        );
        let mut y = 0.;
        let mut bottom = self.height;
        if let Some(r) = adjoining
            && px >= r.x
            && px <= r.x + r.width
        {
            y = r.y.min(0.);
            bottom = bottom.max(r.y + r.height);
        }
        (
            Rect {
                x: (px - 1.).floor(),
                y,
                width: 2.,
                height: bottom - y,
            },
            self.collapsed || self.active() || self.track_width() <= 1.,
        )
    }

    pub fn layout(&self) -> Layout {
        let height = if self.collapsed {
            (self.height - 4.).max(0.)
        } else {
            40.
        };
        let y = ((self.height - height) / 2.).floor();
        let strip = Rect {
            x: 0.,
            y,
            width: self.width.max(1.),
            height,
        };
        let start = self.x(self.start);
        let end = self.x(self.end);
        let frame = Rect {
            x: start - 12.,
            y,
            width: end - start + 24.,
            height,
        };
        let handle = |x: f64| Rect {
            x: x - 6.,
            y,
            width: 24.,
            height,
        };
        let trimmed = self.duration > 0. && (self.start > 0.01 || self.end < self.duration - 0.01);
        let color = match (self.story, self.active()) {
            (true, true) => "#ffd300",
            (false, active) if active || trimmed => "#f8d74a",
            _ => "#ffffff",
        };
        Layout {
            strip,
            frame,
            shows_frame: !self.collapsed && self.trimming,
            curtain_left_width: (start - 1.).max(0.),
            curtain_right_x: end + 1.,
            curtain_right_width: (strip.width - end - 1.).max(0.),
            left_grip_x: 4.5,
            right_grip_x: frame.width - 4.5 - 2.,
            grip_y: ((height - 11.) / 2.).floor(),
            path: frame_path(frame.width, height),
            color,
            left_handle: handle(frame.x),
            right_handle: handle(end),
        }
    }
}

pub fn frame_path(width: f64, height: f64) -> String {
    if !width.is_finite() || !height.is_finite() || width < 18. || height < 18. {
        return String::new();
    }
    let mut path = String::with_capacity(384);
    rounded(&mut path, 0., 0., width, height, 9.);
    if width - 22. >= 4. {
        path.push(' ');
        rounded(&mut path, 11., 1.5, width - 22., height - 3., 2.);
    }
    path
}

fn coordinate(path: &mut String, value: f64) {
    let scaled = value * 1000.;
    let integer = scaled.round_ties_even();
    if value.is_sign_negative()
        || !(0.0..=f64::from(u32::MAX)).contains(&integer)
        || (integer - scaled).abs() == 0.5
    {
        let _ = write!(path, "{value:.3}");
        while path.ends_with('0') {
            path.pop();
        }
        if path.ends_with('.') {
            path.pop();
        }
        return;
    }
    let thousandths = integer as u32;
    let _ = write!(path, "{}", thousandths / 1000);
    let mut fraction = thousandths % 1000;
    if fraction != 0 {
        path.push('.');
        while fraction != 0 {
            path.push(char::from(b'0' + (fraction / 100) as u8));
            fraction = fraction % 100 * 10;
        }
    }
}

fn rounded(path: &mut String, x: f64, y: f64, width: f64, height: f64, r: f64) {
    let k = r * 0.5522847498;
    let right = x + width;
    let bottom = y + height;
    let mut command = |op: char, values: &[f64]| {
        path.push(op);
        for (i, v) in values.iter().enumerate() {
            if i > 0 {
                path.push(' ');
            }
            coordinate(path, *v);
        }
        path.push(' ');
    };
    command('M', &[x + r, y]);
    command('H', &[right - r]);
    command('C', &[right - r + k, y, right, y + r - k, right, y + r]);
    command('V', &[bottom - r]);
    command(
        'C',
        &[
            right,
            bottom - r + k,
            right - r + k,
            bottom,
            right - r,
            bottom,
        ],
    );
    command('H', &[x + r]);
    command('C', &[x + r - k, bottom, x, bottom - r + k, x, bottom - r]);
    command('V', &[y + r]);
    command('C', &[x, y + r - k, x + r - k, y, x + r, y]);
    path.push('Z');
}

#[test]
fn path_coordinates_keep_three_decimal_rounding() {
    for (value, expected) in [
        (-12.005, "-12.005"),
        (-0.0001, "-0"),
        (-0., "-0"),
        (0., "0"),
        (18.1, "18.1"),
        (18.02, "18.02"),
        (18.003, "18.003"),
        (18.9995, "19"),
        (19.0625, "19.062"),
        (19.1875, "19.188"),
        (22.1235, "22.123"),
        (22.1245, "22.125"),
        (4294967.295, "4294967.295"),
        (4294967.296, "4294967.296"),
    ] {
        let mut path = String::from("H");
        coordinate(&mut path, value);
        assert_eq!(path, format!("H{expected}"));
    }
}
