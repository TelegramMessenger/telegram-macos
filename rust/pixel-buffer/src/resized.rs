use crate::{Format, Layout, OVERLAY_BYTE_LIMIT};
use std::borrow::Cow;
use telegram_picture_filters::{averaged, averaged_strided};

impl Layout {
    pub fn resized(self, data: &[u8], width: usize, height: usize) -> Option<Cow<'_, [u8]>> {
        let rows = self.rows(data)?;
        if width == 0 || height == 0 || width > OVERLAY_BYTE_LIMIT / 4 / height {
            return None;
        }
        let (source, target) = ((self.width, self.height), (width, height));
        if source == target {
            return self.pixels(data);
        }
        if self.format == Format::Rgba16 {
            return averaged(&self.render(rows, |pixel| pixel), source, target, false).map(Cow::Owned);
        }
        let mut pixels = averaged_strided(rows, source, self.bytes_per_row, target, width * 4, false)?;
        for pixel in pixels.as_chunks_mut::<4>().0 {
            if self.format == Format::Bgra8 {
                pixel.swap(0, 2);
            }
            if self.opaque {
                pixel[3] = 255;
            }
        }
        Some(Cow::Owned(pixels))
    }
}
