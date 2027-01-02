pub const MAXIMUM_INPUT_BYTES: i64 = 68_719_476_736;
pub const MAXIMUM_PICTURE_SIDE: i32 = 2048;
pub const MAXIMUM_STREAMS: i64 = 64;
pub const AUDIO_RESERVED_STREAMS: i64 = 4;
pub const MAXIMUM_SIDE: i64 = 8192;
pub const MAXIMUM_PIXELS: i64 = 4096 * 4096;
pub const MAXIMUM_SURFACE_BYTES: i64 = 128 * 1024 * 1024;
pub const AUDIO_CAPACITY: i64 = 1024 * 1024;
pub const MAXIMUM_METADATA_STRING_BYTES: i64 = 4096;
pub const MAXIMUM_ARTWORK_BYTES: i64 = 24 * 1024 * 1024;
pub const MAXIMUM_TIME_SECONDS: i64 = i32::MAX as i64;
pub const WATCHDOG_SECONDS: f64 = 8.0;
pub const TIMEOUT_SECONDS: f64 = 10.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MediaDecodePlane {
    pub width: i64,
    pub height: i64,
    pub bytes_per_row: i64,
    pub bytes_per_element: i64,
    pub offset: i64,
}

impl MediaDecodePlane {
    pub const fn new(width: i64, height: i64, bytes_per_row: i64, bytes_per_element: i64, offset: i64) -> Self {
        Self { width, height, bytes_per_row, bytes_per_element, offset }
    }
}

pub const fn admits(audio: bool, streams: i64, audio_streams: i64, maximum: i64, reserved_for_audio: i64) -> bool {
    streams < maximum
        && (audio || (streams as i128) - (audio_streams as i128) < (maximum as i128) - (reserved_for_audio as i128))
}

pub const fn accepts_time(value: i64, timescale: i64) -> bool {
    if timescale <= 0 || timescale > i32::MAX as i64 {
        return false;
    }
    let bound = MAXIMUM_TIME_SECONDS * timescale;
    value >= -bound && value <= bound
}

pub const fn valid_dimensions(width: i64, height: i64) -> bool {
    width > 0 && height > 0 && width <= MAXIMUM_SIDE && height <= MAXIMUM_SIDE && width <= MAXIMUM_PIXELS / height
}

pub const fn valid_plane(
    width: i64,
    height: i64,
    bytes_per_row: i64,
    bytes_per_element: i64,
    offset: i64,
    allocation_size: i64,
) -> bool {
    if width <= 0
        || width > MAXIMUM_SIDE
        || height <= 0
        || height > MAXIMUM_SIDE
        || bytes_per_element <= 0
        || bytes_per_element > 4
        || bytes_per_row <= 0
        || allocation_size <= 0
        || allocation_size > MAXIMUM_SURFACE_BYTES
        || offset < 0
        || offset >= allocation_size
    {
        return false;
    }
    let (minimum_row, min_overflow) = width.overflowing_mul(bytes_per_element);
    let (length, len_overflow) = bytes_per_row.overflowing_mul(height);
    !min_overflow && !len_overflow && bytes_per_row >= minimum_row && length <= allocation_size - offset
}

pub fn valid_planes(
    planes: &[MediaDecodePlane],
    width: i64,
    height: i64,
    alpha: bool,
    bytes_per_sample: i64,
    allocation_size: i64,
) -> bool {
    let expected_count = if alpha { 3 } else { 2 };
    if !valid_dimensions(width, height)
        || (bytes_per_sample != 1 && bytes_per_sample != 2)
        || planes.len() != expected_count
    {
        return false;
    }
    let mut ranges = [(0_i64, 0_i64); 3];
    for (index, plane) in planes.iter().enumerate() {
        let chroma = index == 1;
        let expected_width = if chroma { (width + 1) / 2 } else { width };
        let expected_height = if chroma { (height + 1) / 2 } else { height };
        let expected_bpe = if chroma { bytes_per_sample * 2 } else { bytes_per_sample };
        if plane.width != expected_width
            || plane.height != expected_height
            || plane.bytes_per_element != expected_bpe
            || !valid_plane(
                plane.width,
                plane.height,
                plane.bytes_per_row,
                plane.bytes_per_element,
                plane.offset,
                allocation_size,
            )
        {
            return false;
        }
        let start = plane.offset;
        let end = start + plane.bytes_per_row * plane.height;
        for &(other_start, other_end) in &ranges[..index] {
            if start < other_end && other_start < end {
                return false;
            }
        }
        ranges[index] = (start, end);
    }
    true
}

pub const fn accepts_audio_format(sample_rate: i32, channels: i32, expected_rate: i32, expected_channels: i32) -> bool {
    valid_audio_format(sample_rate, channels) && sample_rate == expected_rate && channels == expected_channels
}

const fn valid_audio_format(sample_rate: i32, channels: i32) -> bool {
    sample_rate >= 8000 && sample_rate <= 192_000 && channels >= 1 && channels <= 2
}

pub fn stream_frame_rate(words: &[[u8; 8]]) -> Option<f64> {
    let [w, h, hz, channels, duration, scale, angle, aspect, rest @ ..] = words else {
        return None;
    };
    let (width, height) = (i64::from_le_bytes(*w), i64::from_le_bytes(*h));
    let rate = i32::try_from(i64::from_le_bytes(*hz)).ok()?;
    let channels = i32::try_from(i64::from_le_bytes(*channels)).ok()?;
    let video = valid_dimensions(width, height) && rate == 0 && channels == 0;
    let audio = width == 0 && height == 0 && valid_audio_format(rate, channels);
    let duration = i64::from_le_bytes(*duration);
    let aspect = f64::from_le_bytes(*aspect);
    if !(video || audio)
        || duration < 0
        || !accepts_time(duration, i64::from_le_bytes(*scale))
        || !f64::from_le_bytes(*angle).is_finite()
        || !(aspect > 0.0 && aspect <= 100.0)
    {
        return None;
    }
    if rest.is_empty() {
        return Some(0.0);
    }
    let (matrix, tail) = rest.split_first_chunk::<6>()?;
    let (present, extra) = tail.split_first()?;
    match i64::from_le_bytes(*present) {
        0 if matrix.iter().all(|v| *v == [0; 8]) => {}
        1 => {
            let values = matrix.map(f64::from_le_bytes);
            let [a, b, c, d, _, _] = values;
            if !values.iter().all(|v| v.abs() <= 32768.0) || (a * d - b * c).abs() <= 1e-12 {
                return None;
            }
        }
        _ => return None,
    }
    let frame_rate = match extra {
        [] => 0.0,
        [_] if audio => 0.0,
        [fps] => f64::from_le_bytes(*fps),
        _ => return None,
    };
    (0.0..=1000.0).contains(&frame_rate).then_some(frame_rate)
}
