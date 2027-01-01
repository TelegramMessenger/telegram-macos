#![forbid(unsafe_code)]

mod frame_plan;
mod limits;
mod reply;
mod resources;
mod time;

pub use frame_plan::{Conversion, FrameFormat, FramePlan, Size};
pub use limits::{
    AUDIO_CAPACITY, AUDIO_RESERVED_STREAMS, MAXIMUM_ARTWORK_BYTES, MAXIMUM_INPUT_BYTES, MAXIMUM_METADATA_STRING_BYTES,
    MAXIMUM_PICTURE_SIDE, MAXIMUM_PIXELS, MAXIMUM_SIDE, MAXIMUM_STREAMS, MAXIMUM_SURFACE_BYTES, MAXIMUM_TIME_SECONDS,
    MediaDecodePlane, TIMEOUT_SECONDS, WATCHDOG_SECONDS, accepts_audio_format, accepts_time, admits, valid_dimensions,
    valid_plane, valid_planes,
};
pub use reply::{valid_reply, valid_stream};
pub use resources::{StreamBudget, StreamBudgetCore, SurfaceBudget, SurfaceBudgetCore};
pub use time::PortableMediaTime;
