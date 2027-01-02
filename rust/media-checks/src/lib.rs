#![forbid(unsafe_code)]

mod frame_plan;
mod limits;
mod queue;
mod reply;
mod request;
mod resources;
mod time;

pub use frame_plan::{Conversion, FrameFormat, FramePlan, Size};
pub use limits::{
    AUDIO_CAPACITY, AUDIO_RESERVED_STREAMS, MAXIMUM_ARTWORK_BYTES, MAXIMUM_INPUT_BYTES, MAXIMUM_METADATA_STRING_BYTES,
    MAXIMUM_PICTURE_SIDE, MAXIMUM_PIXELS, MAXIMUM_SIDE, MAXIMUM_STREAMS, MAXIMUM_SURFACE_BYTES, MAXIMUM_TIME_SECONDS,
    MediaDecodePlane, TIMEOUT_SECONDS, WATCHDOG_SECONDS, accepts_audio_format, accepts_time, admits, stream_frame_rate, valid_dimensions,
    valid_plane, valid_planes,
};
pub use queue::{ReadAction, ReadBuffer, ReadEvent, ReadQueue};
pub use reply::valid_reply;
pub use request::request;
pub use resources::{StreamBudget, StreamBudgetCore, SurfaceBudget, SurfaceBudgetCore};
pub use telegram_media_wire::write_header;
pub use time::PortableMediaTime;
