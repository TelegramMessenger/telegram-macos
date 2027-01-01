use crate::key::SourceKind;
use crate::limits::{
    MAX_FPS, MAXIMUM_BATCH_FRAMES, MAXIMUM_BATCH_STEP, MAXIMUM_FRAME_BYTES, MAXIMUM_FRAME_INDEX,
    MAXIMUM_ROW_BYTES, MAXIMUM_SIDE, MIN_FPS, batch_capacity, byte_count, is_valid_dimensions,
};
use crate::source::BatchSpec;

pub const DEFAULT_RETRY_ATTEMPTS: u8 = 8;
pub const INITIAL_RETRY_MS: u32 = 200;
pub const MAXIMUM_RETRY_MS: u32 = 3_200;

pub fn detect_media_kind(bytes: &[u8]) -> Option<SourceKind> {
    if bytes.len() >= 4 && bytes[0..4] == [0x1A, 0x45, 0xDF, 0xA3] {
        return Some(SourceKind::VideoWebm);
    }
    if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        return Some(SourceKind::StillImage);
    }
    if bytes.len() >= 8 && bytes[0..8] == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
        return Some(SourceKind::StillImage);
    }
    if bytes.len() >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B {
        return Some(SourceKind::Lottie);
    }
    let text = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(bytes);
    let first = text.iter().copied().find(|b| !b.is_ascii_whitespace())?;
    if first == b'{' {
        return Some(SourceKind::Lottie);
    }
    None
}

pub fn resolve_loaded_kind(
    registered: SourceKind,
    loaded: Option<SourceKind>,
    bytes_prefix: &[u8],
) -> Option<SourceKind> {
    if let Some(kind) = loaded
        && kind != SourceKind::Auto
    {
        return Some(kind);
    }
    if registered != SourceKind::Auto {
        return Some(registered);
    }
    detect_media_kind(bytes_prefix)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct VideoTrack {
    pub width: u32,
    pub height: u32,
    pub rate: u32,
    pub known_frames: Option<usize>,
}

impl VideoTrack {
    pub fn new(width: i32, height: i32, rate: i32, known_frames: Option<usize>) -> Option<Self> {
        if !is_valid_dimensions(width, height) || !(MIN_FPS..=MAX_FPS).contains(&rate) {
            return None;
        }
        if let Some(frames) = known_frames
            && (frames == 0 || frames > MAXIMUM_FRAME_INDEX as usize)
        {
            return None;
        }
        Some(Self { width: width as u32, height: height as u32, rate: rate as u32, known_frames })
    }

    pub fn record_eof(&mut self, discovered: usize) -> Option<usize> {
        if discovered == 0 || discovered > MAXIMUM_FRAME_INDEX as usize {
            return None;
        }
        if self.known_frames.is_none() {
            self.known_frames = Some(discovered);
        }
        self.known_frames
    }

    pub fn checked_batch(
        &self,
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
    ) -> Option<BatchSpec> {
        if count == 0 || count > MAXIMUM_BATCH_FRAMES as usize {
            return None;
        }
        if step == 0 || step > MAXIMUM_BATCH_STEP as usize {
            return None;
        }
        let w = i32::try_from(width).ok()?;
        let h = i32::try_from(height).ok()?;
        if !is_valid_dimensions(w, h) {
            return None;
        }
        let row_bytes = w.checked_mul(4)?;
        if row_bytes as usize > MAXIMUM_ROW_BYTES {
            return None;
        }
        let frame_bytes = byte_count(h, row_bytes)?;
        if frame_bytes > MAXIMUM_FRAME_BYTES {
            return None;
        }
        let max_count = batch_capacity(frame_bytes);
        if count > max_count {
            return None;
        }
        let effective_first = match self.known_frames {
            Some(total) if total > 0 => {
                if first >= total {
                    return None;
                }
                first
            }
            _ => {
                if first >= MAXIMUM_FRAME_INDEX as usize {
                    return None;
                }
                first
            }
        };
        let effective_count = match self.known_frames {
            Some(total) => {
                let remaining = total.checked_sub(effective_first)?;
                let max_in_range = (remaining.checked_sub(1)? / step).checked_add(1)?;
                count.min(max_in_range)
            }
            None => count,
        };
        if effective_count == 0 {
            return None;
        }
        let _total_bytes = frame_bytes.checked_mul(effective_count)?;
        Some(BatchSpec {
            frame: i32::try_from(effective_first).ok()?,
            count: i32::try_from(effective_count).ok()?,
            step: i32::try_from(step).ok()?,
            width: w,
            height: h,
            bytes_per_row: row_bytes,
        })
    }

    pub fn is_last_in_batch(&self, batch: BatchSpec, delivered_count: usize, eof_reached: bool) -> bool {
        if eof_reached {
            return true;
        }
        let Some(total) = self.known_frames else {
            return false;
        };
        if delivered_count == 0 {
            return true;
        }
        let last = batch.frame as usize + (delivered_count - 1) * (batch.step as usize);
        last + 1 >= total
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RetryPolicy {
    pub attempts: u8,
    pub max_attempts: u8,
}

impl Default for RetryPolicy {
    fn default() -> Self {
        Self { attempts: 0, max_attempts: DEFAULT_RETRY_ATTEMPTS }
    }
}

impl RetryPolicy {
    pub fn next_delay_ms(&mut self, retryable: bool) -> Option<u32> {
        if !retryable || self.attempts >= self.max_attempts {
            return None;
        }
        let shift = u32::from(self.attempts.min(10));
        self.attempts = self.attempts.saturating_add(1);
        let delay = INITIAL_RETRY_MS.saturating_mul(1u32 << shift);
        Some(delay.min(MAXIMUM_RETRY_MS))
    }

    pub fn reset(&mut self) {
        self.attempts = 0;
    }
}

pub fn rgba_to_bgra(rgba: &[u8], width: usize, height: usize, row_bytes: usize) -> Option<Vec<u8>> {
    if width == 0 || height == 0 || width > MAXIMUM_SIDE as usize || height > MAXIMUM_SIDE as usize {
        return None;
    }
    let src_row = width.checked_mul(4)?;
    if row_bytes < src_row || row_bytes > MAXIMUM_ROW_BYTES || row_bytes % 4 != 0 {
        return None;
    }
    let src_total = src_row.checked_mul(height)?;
    let dst_total = row_bytes.checked_mul(height)?;
    if rgba.len() != src_total || dst_total > MAXIMUM_FRAME_BYTES {
        return None;
    }
    let mut out = vec![0u8; dst_total];
    for y in 0..height {
        let src_line = &rgba[y * src_row..(y + 1) * src_row];
        let dst_line = &mut out[y * row_bytes..y * row_bytes + src_row];
        for (src_px, dst_px) in src_line.chunks_exact(4).zip(dst_line.chunks_exact_mut(4)) {
            dst_px[0] = src_px[2];
            dst_px[1] = src_px[1];
            dst_px[2] = src_px[0];
            dst_px[3] = src_px[3];
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_all_supported_media_headers() {
        assert_eq!(detect_media_kind(&[0x1A, 0x45, 0xDF, 0xA3, 0x9F]), Some(SourceKind::VideoWebm));
        assert_eq!(detect_media_kind(b"RIFF\x24\x00\x00\x00WEBPVP8 "), Some(SourceKind::StillImage));
        assert_eq!(
            detect_media_kind(&[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00]),
            Some(SourceKind::StillImage)
        );
        assert_eq!(detect_media_kind(&[0x1F, 0x8B, 0x08, 0x00]), Some(SourceKind::Lottie));
        assert_eq!(detect_media_kind(b"  \n\t{\"v\":\"5.5.0\"}"), Some(SourceKind::Lottie));
        assert_eq!(detect_media_kind(b"RIFF\x24\x00\x00\x00AVI "), None);
        assert_eq!(detect_media_kind(b"\xEF\xBB\xBF{\"v\":\"5.5.0\"}"), Some(SourceKind::Lottie));
        assert_eq!(detect_media_kind(b"\xEF\xBB\xBF\r\n  {\"v\":\"5.5.0\"}"), Some(SourceKind::Lottie));
        assert_eq!(detect_media_kind(b"\xEF\xBB\xBFtext"), None);
        assert_eq!(detect_media_kind(b"\xEF\xBB\xBF"), None);
        assert_eq!(detect_media_kind(b""), None);
        assert_eq!(detect_media_kind(b"random text"), None);
    }

    #[test]
    fn resolves_loaded_kind_with_explicit_priority() {
        let webm = [0x1A, 0x45, 0xDF, 0xA3];
        let webp = b"RIFF\x00\x00\x00\x00WEBP";
        assert_eq!(resolve_loaded_kind(SourceKind::Auto, Some(SourceKind::VideoWebm), b""), Some(SourceKind::VideoWebm));
        assert_eq!(resolve_loaded_kind(SourceKind::Auto, Some(SourceKind::StillImage), b""), Some(SourceKind::StillImage));
        assert_eq!(resolve_loaded_kind(SourceKind::Auto, None, &webm), Some(SourceKind::VideoWebm));
        assert_eq!(resolve_loaded_kind(SourceKind::Auto, None, webp), Some(SourceKind::StillImage));
        assert_eq!(resolve_loaded_kind(SourceKind::Auto, Some(SourceKind::Auto), &webm), Some(SourceKind::VideoWebm));
        assert_eq!(resolve_loaded_kind(SourceKind::Lottie, None, b"garbage"), Some(SourceKind::Lottie));
        assert_eq!(resolve_loaded_kind(SourceKind::Auto, None, b"garbage"), None);
    }

    #[test]
    fn video_track_discovers_frame_count_on_first_loop() {
        let mut track = VideoTrack::new(512, 512, 30, None).unwrap();
        assert_eq!(track.known_frames, None);
        let first_batch = track.checked_batch(0, 4, 1, 64, 64).unwrap();
        assert_eq!((first_batch.frame, first_batch.count), (0, 4));
        assert!(!track.is_last_in_batch(first_batch, 4, false));
        assert!(track.is_last_in_batch(first_batch, 2, true));

        assert_eq!(track.record_eof(0), None);
        assert_eq!(track.record_eof(6), Some(6));
        assert_eq!(track.record_eof(9), Some(6));

        let tail = track.checked_batch(4, 4, 1, 64, 64).unwrap();
        assert_eq!((tail.frame, tail.count), (4, 2));
        assert!(track.is_last_in_batch(tail, 2, false));
        assert!(track.checked_batch(6, 1, 1, 64, 64).is_none());
    }

    #[test]
    fn retry_policy_backs_off_and_caps_attempts() {
        let mut policy = RetryPolicy::default();
        assert_eq!(policy.next_delay_ms(false), None);
        assert_eq!(policy.next_delay_ms(true), Some(200));
        assert_eq!(policy.next_delay_ms(true), Some(400));
        assert_eq!(policy.next_delay_ms(true), Some(800));
        assert_eq!(policy.next_delay_ms(true), Some(1_600));
        assert_eq!(policy.next_delay_ms(true), Some(3_200));
        assert_eq!(policy.next_delay_ms(true), Some(3_200));
        assert_eq!(policy.next_delay_ms(true), Some(3_200));
        assert_eq!(policy.next_delay_ms(true), Some(3_200));
        assert_eq!(policy.next_delay_ms(true), None);
        policy.reset();
        assert_eq!(policy.next_delay_ms(true), Some(200));
    }

    #[test]
    fn converts_rgba_to_bgra_with_stride_padding() {
        let rgba = [
            10, 20, 30, 255, 40, 50, 60, 128,
            70, 80, 90, 64, 100, 110, 120, 255,
        ];
        let bgra = rgba_to_bgra(&rgba, 2, 2, 12).unwrap();
        assert_eq!(bgra.len(), 24);
        assert_eq!(&bgra[0..12], &[30, 20, 10, 255, 60, 50, 40, 128, 0, 0, 0, 0]);
        assert_eq!(&bgra[12..24], &[90, 80, 70, 64, 120, 110, 100, 255, 0, 0, 0, 0]);
        assert!(rgba_to_bgra(&rgba, 2, 2, 4).is_none());
        assert!(rgba_to_bgra(&rgba, 2, 2, 10).is_none());
        assert!(rgba_to_bgra(&rgba[..8], 2, 2, 8).is_none());
    }
}
