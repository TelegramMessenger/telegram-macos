pub const MAXIMUM_KEY_PATH_LENGTH: usize = 1024;
pub const MAXIMUM_KEY_COLOR_PAIRS: usize = 64;
pub const MAXIMUM_KEY_COLOR_NAME_BYTES: usize = 256;
pub const DEFAULT_MAX_IN_FLIGHT: usize = 16;
pub const MAXIMUM_JSON_SIZE: usize = 32 * 1024 * 1024;
pub const MAXIMUM_COLORS: usize = 256;
pub const MAXIMUM_SIDE: i32 = 16384;
pub const MAXIMUM_FRAME_BYTES: usize = 256 * 1024 * 1024;
pub const MAXIMUM_BATCH_FRAMES: i32 = 4;
pub const MAXIMUM_BATCH_STEP: i32 = 2;
pub const BATCH_BYTE_BUDGET: usize = 1024 * 1024;
pub const MAXIMUM_ROW_BYTES: usize = MAXIMUM_SIDE as usize * 4 + 4096;
pub const MAXIMUM_FRAME_INDEX: i32 = 100_000;
pub const MIN_FPS: i32 = 1;
pub const MAX_FPS: i32 = 240;
pub const TIMING_BYTES: usize = 8;
pub const MAXIMUM_REPLY_FRAME_BYTES: usize = (64 << 20) - TIMING_BYTES;
pub const SLOW_FRAME_SECONDS: f64 = 0.5;
pub const LONGEST_RENDER_SECONDS: f64 = 16.0;

pub fn is_valid_dimensions(width: i32, height: i32) -> bool {
    width > 0 && height > 0 && width <= MAXIMUM_SIDE && height <= MAXIMUM_SIDE
}

pub fn byte_count(height: i32, bytes_per_row: i32) -> Option<usize> {
    let height = usize::try_from(height).ok()?;
    let bytes_per_row = usize::try_from(bytes_per_row).ok()?;
    height.checked_mul(bytes_per_row)
}

pub fn is_valid_frame(width: i32, height: i32, bytes_per_row: i32) -> bool {
    if !is_valid_dimensions(width, height) {
        return false;
    }
    let Some(min_row) = width.checked_mul(4) else {
        return false;
    };
    if bytes_per_row < min_row || (bytes_per_row as usize) > MAXIMUM_ROW_BYTES || bytes_per_row % 4 != 0 {
        return false;
    }
    byte_count(height, bytes_per_row).is_some_and(|total| total <= MAXIMUM_FRAME_BYTES)
}

pub fn is_valid_timing(start: i32, end: i32, fps: i32) -> bool {
    start >= 0 && start <= end && end <= MAXIMUM_FRAME_INDEX && (MIN_FPS..=MAX_FPS).contains(&fps)
}

pub fn batch_capacity(frame_bytes: usize) -> usize {
    if frame_bytes == 0 || frame_bytes > MAXIMUM_FRAME_BYTES {
        return 0;
    }
    (MAXIMUM_BATCH_FRAMES as usize).min((BATCH_BYTE_BUDGET / frame_bytes).max(1))
}

pub fn is_valid_batch(
    frame: i32,
    count: i32,
    step: i32,
    width: i32,
    height: i32,
    bytes_per_row: i32,
) -> bool {
    if !(0..=MAXIMUM_FRAME_INDEX).contains(&frame)
        || !(1..=MAXIMUM_BATCH_STEP).contains(&step)
        || !is_valid_frame(width, height, bytes_per_row)
        || count <= 0
    {
        return false;
    }
    let Some(frame_bytes) = byte_count(height, bytes_per_row) else {
        return false;
    };
    if (count as usize) > batch_capacity(frame_bytes) {
        return false;
    }
    (count - 1)
        .checked_mul(step)
        .is_some_and(|span| span <= MAXIMUM_FRAME_INDEX - frame)
}

pub fn mirror_rows_bgra(
    bytes: &mut [u8],
    width: usize,
    height: usize,
    row_bytes: usize,
    count: usize,
) -> bool {
    let Some(pixel_bytes) = width.checked_mul(4) else {
        return false;
    };
    if width == 0 || height == 0 || count == 0 || row_bytes < pixel_bytes {
        return false;
    }
    let Some(frame_bytes) = height.checked_mul(row_bytes) else {
        return false;
    };
    let Some(total) = frame_bytes.checked_mul(count) else {
        return false;
    };
    if bytes.len() < total {
        return false;
    }
    if width <= 1 {
        return true;
    }
    for frame in 0..count {
        let frame_start = frame * frame_bytes;
        for y in 0..height {
            let row_start = frame_start + y * row_bytes;
            let row = &mut bytes[row_start..row_start + pixel_bytes];
            let mut left = 0usize;
            let mut right = pixel_bytes - 4;
            while left < right {
                row.swap(left, right);
                row.swap(left + 1, right + 1);
                row.swap(left + 2, right + 2);
                row.swap(left + 3, right + 3);
                left += 4;
                right -= 4;
            }
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frame_and_timing_limits_match_boundary_values() {
        let row = MAXIMUM_SIDE * 4;
        let rows = (MAXIMUM_FRAME_BYTES / row as usize) as i32;
        assert!(is_valid_frame(MAXIMUM_SIDE, rows, row));
        assert!(!is_valid_frame(MAXIMUM_SIDE, rows + 1, row));
        assert!(is_valid_frame(1, 1, MAXIMUM_ROW_BYTES as i32));
        assert!(!is_valid_frame(1, 1, MAXIMUM_ROW_BYTES as i32 + 4));
        assert!(!is_valid_frame(0, 1, 4));
        assert!(!is_valid_frame(1, 0, 4));
        assert!(!is_valid_frame(100, 1, 396));
        assert!(!is_valid_frame(100, 1, 402));

        assert!(is_valid_timing(0, 30, 1));
        assert!(is_valid_timing(0, MAXIMUM_FRAME_INDEX, 240));
        assert!(!is_valid_timing(-1, 30, 30));
        assert!(!is_valid_timing(10, 9, 30));
        assert!(!is_valid_timing(0, MAXIMUM_FRAME_INDEX + 1, 30));
        assert!(!is_valid_timing(0, 30, 0));
        assert!(!is_valid_timing(0, 30, 241));
    }

    #[test]
    fn batch_capacity_and_validation() {
        assert_eq!(batch_capacity(0), 0);
        assert_eq!(batch_capacity(MAXIMUM_FRAME_BYTES + 1), 0);
        assert_eq!(batch_capacity(256 * 1024), 4);
        assert_eq!(batch_capacity(512 * 1024), 2);
        assert_eq!(batch_capacity(2 * 1024 * 1024), 1);

        assert!(is_valid_batch(0, 4, 2, 64, 64, 256));
        assert!(!is_valid_batch(0, 5, 1, 64, 64, 256));
        assert!(!is_valid_batch(0, 2, 3, 64, 64, 256));
        assert!(!is_valid_batch(MAXIMUM_FRAME_INDEX, 2, 1, 64, 64, 256));
    }

    #[test]
    fn mirror_rows_flips_pixels_horizontally_and_keeps_padding() {
        let mut buf = vec![
            1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 99, 99, 99, 99,
            13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 88, 88, 88, 88,
        ];
        assert!(mirror_rows_bgra(&mut buf, 3, 2, 16, 1));
        assert_eq!(
            buf,
            vec![
                9, 10, 11, 12, 5, 6, 7, 8, 1, 2, 3, 4, 99, 99, 99, 99,
                21, 22, 23, 24, 17, 18, 19, 20, 13, 14, 15, 16, 88, 88, 88, 88,
            ]
        );
        assert!(!mirror_rows_bgra(&mut buf[..4], 3, 2, 16, 1));
    }
}
