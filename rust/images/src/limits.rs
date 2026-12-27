pub const MAXIMUM_SOURCE_PIXELS: i64 = 100_000_000;
pub const MAXIMUM_FRAMES: usize = 4096;
pub const MAXIMUM_PROPERTY_NODES: usize = 4096;

pub fn valid_source(width: i64, height: i64) -> bool {
    width > 0 && height > 0 && width <= 65536 && height <= 65536 && width * height <= MAXIMUM_SOURCE_PIXELS
}
