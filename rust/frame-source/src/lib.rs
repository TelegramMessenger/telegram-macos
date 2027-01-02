#![forbid(unsafe_code)]

pub mod cache;
pub mod key;
pub mod limits;
pub mod media;
pub mod policy;
pub mod source;

pub use cache::{DEFAULT_CACHE_BYTES, FrameCache};
pub use key::{
    CanonicalDescriptor, ColorValue, Descriptor, NamedKeyError, ParsedNamedKey, SourceKind,
    derive_key, parse_named_key,
};
pub use media::{
    DEFAULT_RETRY_ATTEMPTS, INITIAL_RETRY_MS, MAXIMUM_RETRY_MS, RetryPolicy, VideoTrack,
    detect_media_kind, resolve_loaded_kind, rgba_to_bgra,
};
pub use limits::{
    BATCH_BYTE_BUDGET, DEFAULT_MAX_IN_FLIGHT, LONGEST_RENDER_SECONDS, MAX_FPS, MAXIMUM_BATCH_FRAMES,
    MAXIMUM_BATCH_STEP, MAXIMUM_COLORS, MAXIMUM_FRAME_BYTES, MAXIMUM_FRAME_INDEX, MAXIMUM_JSON_SIZE,
    MAXIMUM_KEY_COLOR_NAME_BYTES, MAXIMUM_KEY_COLOR_PAIRS, MAXIMUM_KEY_PATH_LENGTH,
    MAXIMUM_REPLY_FRAME_BYTES, MAXIMUM_ROW_BYTES, MAXIMUM_SIDE, MIN_FPS, SLOW_FRAME_SECONDS,
    TIMING_BYTES, batch_capacity, byte_count, is_valid_batch, is_valid_dimensions, is_valid_frame,
    is_valid_timing, mirror_rows_bgra,
};
pub use policy::{
    ChargeKind, FAILURES_BEFORE_POISONED, MAXIMUM_TERMINAL_PAYLOADS, POISON_BASE, POISON_LIMIT,
    RenderPolicy, SUSPICIONS_PER_STRIKE, error_outcome,
};
pub use source::{
    Action, BatchSpec, CacheReadPlan, CacheStorePlan, FailureReason, FrameSource, OpenInfo, Reply,
    StepOutput,
};
