#![forbid(unsafe_code)]

mod parts;
mod speech_vad;
mod sticker;
mod transcription;
mod voice_prepared;
mod waveform;

pub use speech_vad::{FRAME_SIZE, PADDING_FRAMES, RMS_THRESHOLD, is_speaking, speech_only, speech_rms};
pub use sticker::{OUTLINE_RADIUS, SubjectSticker};
pub use transcription::VoicePcm48;
pub use voice_prepared::VoicePrepared;
pub use waveform::{
    AudioWaveform, MAX_BITSTREAM_BYTES, MAX_PEAKS_COUNT, MAX_WAVEFORM_SAMPLES, make_bitstream, peaks_from_samples,
    peaks_raw_from_samples,
};
