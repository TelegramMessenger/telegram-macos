pub const MAXIMUM_SIDE: usize = 65536;
pub const MAXIMUM_SOURCE_PIXELS: usize = 100_000_000;
pub const MAXIMUM_PAGES: usize = 4096;
pub const MAXIMUM_RAW_BYTES: usize = 512 * 1024 * 1024;
pub const PROFILE_BYTES: usize = 8 * 1024 * 1024;
pub const SPARE_BYTES: usize = 65536;

pub fn is_valid_source(width: usize, height: usize) -> bool {
    (1..=MAXIMUM_SIDE).contains(&width)
        && (1..=MAXIMUM_SIDE).contains(&height)
        && width * height <= MAXIMUM_SOURCE_PIXELS
}
