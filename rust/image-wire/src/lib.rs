#![forbid(unsafe_code)]

mod reply;
mod request;
pub mod wire;

pub use reply::{Property, Reply};
pub use request::{Format, Options, Request, SvgSlot, valid_frame};

pub const MAXIMUM_COLOR_SPACE_BYTES: usize = 1024 * 1024;
pub const MAXIMUM_SIDE: i64 = 8192;
pub const MAXIMUM_OUTPUT_BYTES: i64 = 64 * 1024 * 1024;

pub fn valid_output(width: i64, height: i64, pixel: i64) -> bool {
    matches!(pixel, 4 | 8)
        && (1..=MAXIMUM_SIDE).contains(&width)
        && (1..=MAXIMUM_SIDE).contains(&height)
        && width * height <= MAXIMUM_OUTPUT_BYTES / pixel
}

pub fn valid_payload(bytes: i64, surface: bool) -> bool {
    (0..=MAXIMUM_OUTPUT_BYTES).contains(&bytes) && (!surface || bytes == 0)
}

fn valid_row(width: i64, height: i64, pixel: i64, row: i64) -> bool {
    valid_output(width, height, pixel)
        && (width * pixel..=width * pixel + 4096).contains(&row)
        && row % pixel == 0
}

pub fn valid_pixels(width: i64, height: i64, pixel: i64, row: i64, bytes: i64, maximum: i64) -> bool {
    width <= maximum
        && height <= maximum
        && valid_row(width, height, pixel, row)
        && bytes <= MAXIMUM_OUTPUT_BYTES
        && row * height == bytes
}

pub fn valid_surface(width: i64, height: i64, format: i64, stride: i64, planes: i64, row: i64, allocation: i64) -> bool {
    format == 0x4247_5241
        && stride == 4
        && planes == 0
        && valid_row(width, height, stride, row)
        && (row * height..=MAXIMUM_OUTPUT_BYTES).contains(&allocation)
}

pub fn needs_thumbnail(width: i64, height: i64, requested: i64, thumbnail: bool) -> bool {
    thumbnail || width.max(height) > requested || !valid_output(width, height, 4)
}

pub fn scaled_size(width: i64, height: i64, maximum: i64) -> [i64; 2] {
    let ratio = 1.0_f64.min(maximum as f64 / width.max(height) as f64);
    [width, height].map(|side| ((side as f64 * ratio) as i64).max(1))
}

pub fn raster(width: i64, height: i64, maximum: i64, depth: i64, subsample: bool, webp: bool) -> Option<[i64; 2]> {
    if width <= 0 || height <= 0 || depth < 0 {
        return None;
    }
    let longest = width.max(height);
    let factor = if subsample && maximum < longest {
        [8, 4, 2].into_iter().find(|f| longest / f >= maximum).unwrap_or(1)
    } else {
        1
    };
    let stride = if webp { 40 } else { (depth.checked_add(7)? / 8).max(1).checked_mul(8)? };
    let side = |length| (length - 1) / factor + 1;
    let bytes = side(width).checked_mul(side(height))?.checked_mul(stride)?;
    Some([bytes, factor])
}

pub fn allocation_bytes(row: i64, height: i64, alignment: i64) -> Option<i64> {
    if row <= 0 || height <= 0 || row > MAXIMUM_OUTPUT_BYTES / height || alignment <= 0 {
        return None;
    }
    let bytes = row * height;
    let padding = (alignment - bytes % alignment) % alignment;
    (padding <= MAXIMUM_OUTPUT_BYTES - bytes).then(|| bytes + padding)
}

pub fn thumbnail_side(width: i64, height: i64, requested: i64, pixel: i64, limit: i64) -> Option<i64> {
    if !matches!(pixel, 4 | 8) || !(1..=MAXIMUM_SIDE).contains(&requested) || limit < pixel {
        return None;
    }
    let area = width.checked_mul(height)?;
    if width <= 0 || height <= 0 {
        return None;
    }
    let scale = ((limit / pixel) as f64 / area as f64).sqrt().min(1.0);
    Some(((width.max(height) as f64 * scale) as i64).clamp(1, requested))
}
