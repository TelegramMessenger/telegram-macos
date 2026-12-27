use telegram_tiff_pictures::Size;

pub const HEADER_BYTES: usize = 65536;
pub const MAXIMUM_SIDE: usize = 65536;
const MAXIMUM_PIXELS: usize = 1 << 24;
const MAXIMUM_OUTPUT_SIDE: usize = 8192;
const NEEDED_PIXEL_BYTES: usize = 20;

pub fn is_valid_source(size: Size) -> bool {
    (1..=MAXIMUM_SIDE).contains(&size.width)
        && (1..=MAXIMUM_SIDE).contains(&size.height)
        && size.width * size.height <= MAXIMUM_PIXELS
}

pub fn is_valid_target(source: Size, target: Size) -> bool {
    (1..=source.width.min(MAXIMUM_OUTPUT_SIDE)).contains(&target.width)
        && (1..=source.height.min(MAXIMUM_OUTPUT_SIDE)).contains(&target.height)
}

pub fn needed_bytes(source: Size, target: Size) -> usize {
    source.width * source.height * NEEDED_PIXEL_BYTES + target.width * target.height * 4
}
