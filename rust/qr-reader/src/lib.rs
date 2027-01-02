#![forbid(unsafe_code)]

mod correction;
mod encoding;
mod finder;
mod grid;
mod message;
mod parts;
mod picture;
mod projection;
mod version;

pub use correction::Correction;
pub use encoding::Encoding;
pub use message::QrMessage;
pub use picture::{QrPicture, QrPixels};
pub use version::QrVersion;

const MAXIMUM_CODES: usize = 64;
const MAXIMUM_WORK: i64 = 2_000_000;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct QrPoint {
    pub x: f64,
    pub y: f64,
}

impl QrPoint {
    pub const ZERO: Self = Self { x: 0.0, y: 0.0 };

    #[inline(always)]
    pub const fn new(x: f64, y: f64) -> Self {
        Self { x, y }
    }

    #[inline(always)]
    pub(crate) fn add(self, other: Self) -> Self {
        Self { x: self.x + other.x, y: self.y + other.y }
    }

    #[inline(always)]
    pub(crate) fn sub(self, other: Self) -> Self {
        Self { x: self.x - other.x, y: self.y - other.y }
    }

    #[inline(always)]
    pub(crate) fn mul_scalar(self, s: f64) -> Self {
        Self { x: self.x * s, y: self.y * s }
    }

    #[inline(always)]
    pub(crate) fn div_scalar(self, s: f64) -> Self {
        Self { x: self.x / s, y: self.y / s }
    }

    #[inline(always)]
    pub(crate) fn add_scalar(self, s: f64) -> Self {
        Self { x: self.x + s, y: self.y + s }
    }

    #[inline(always)]
    pub(crate) fn neg(self) -> Self {
        Self { x: -self.x, y: -self.y }
    }

    #[inline(always)]
    pub(crate) fn dot(self, other: Self) -> f64 {
        self.x * other.x + self.y * other.y
    }

    #[inline(always)]
    pub(crate) fn norm_sq(self) -> f64 {
        self.x * self.x + self.y * self.y
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct QrCode {
    pub text: String,
    pub bytes: Vec<u8>,
    pub top_left: QrPoint,
    pub top_right: QrPoint,
    pub bottom_left: QrPoint,
    pub bottom_right: QrPoint,
}

#[inline(always)]
pub(crate) fn swift_min_f64(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}

#[inline(always)]
pub(crate) fn swift_max_f64(x: f64, y: f64) -> f64 {
    if y >= x { y } else { x }
}

pub fn codes_in_rgba(pixels: &[u8], width: usize, height: usize) -> Vec<QrCode> {
    let Some(row_bytes) = width.checked_mul(4) else {
        return Vec::new();
    };
    if row_bytes.checked_mul(height) != Some(pixels.len()) {
        return Vec::new();
    }
    codes_in_rgba_strided(pixels, width, height, row_bytes)
}

pub fn codes_in_rgba_strided(pixels: &[u8], width: usize, height: usize, row_bytes: usize) -> Vec<QrCode> {
    QrPicture::pixels_from_rgba_strided(pixels, width, height, row_bytes).and_then(QrPixels::codes).unwrap_or_default()
}

struct Scan {
    work: i64,
    grids: Vec<grid::Footprint>,
    codes: Vec<QrCode>,
}

impl Scan {
    fn new() -> Self {
        Self { work: MAXIMUM_WORK, grids: Vec::new(), codes: Vec::new() }
    }

    fn full(&self) -> bool {
        self.work <= 0 || self.codes.len() >= MAXIMUM_CODES
    }
}

fn codes_in(levels: &[QrPicture], width: usize, height: usize, scan: &mut Scan) {
    let patterns = finder::finder_patterns_in(levels);
    let groups = finder::corner_groups(&patterns);
    let width_f = width as f64;
    let height_f = height as f64;
    for corners in groups {
        if scan.full() {
            break;
        }
        let centers = [corners.first.center, corners.right.center, corners.below.center];
        if scan.grids.iter().any(|g| centers.iter().any(|&c| g.contains(c))) {
            continue;
        }
        scan.work -= 1000;
        let Some(mut grid) = grid::Grid::new(corners, levels) else {
            continue;
        };
        let size = grid.version().size() as i64;
        scan.work -= size * size * 4;
        let Some((message, is_mirrored)) = grid.message() else {
            continue;
        };
        let corner = |x: f64, y: f64| -> QrPoint {
            let place = if is_mirrored { grid.corner(y, x) } else { grid.corner(x, y) };
            QrPoint::new(
                swift_min_f64(swift_max_f64(0.0, place.x / width_f), 1.0),
                swift_min_f64(swift_max_f64(0.0, 1.0 - place.y / height_f), 1.0),
            )
        };
        let top_left = corner(0.0, 0.0);
        let top_right = corner(1.0, 0.0);
        let bottom_left = corner(0.0, 1.0);
        let bottom_right = corner(1.0, 1.0);
        scan.grids.push(grid.footprint());
        if message.text.is_empty() {
            continue;
        }
        scan.codes.push(QrCode {
            text: message.text,
            bytes: message.bytes,
            top_left,
            top_right,
            bottom_left,
            bottom_right,
        });
    }
}
