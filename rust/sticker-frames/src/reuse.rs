#[derive(Debug, PartialEq, Eq)]
pub enum Frame<Pixels> {
    Decoded(Pixels),
    SameAsPrevious,
}

pub struct Reuse {
    enabled: bool,
    last_frame: Option<i64>,
    last_bytes: Vec<u8>,
}

impl Reuse {
    pub fn new(enabled: bool) -> Self {
        Self { enabled, last_frame: None, last_bytes: Vec::new() }
    }

    pub fn read<Pixels>(
        &mut self,
        frame: i64,
        previous_frame: Option<i64>,
        stored: Option<&[u8]>,
        decode: impl FnOnce(&[u8]) -> Option<Pixels>,
    ) -> Option<Frame<Pixels>> {
        let last_frame = self.last_frame.take();
        let stored = stored?;
        if previous_frame.is_some() && previous_frame == last_frame && stored == self.last_bytes {
            self.last_frame = Some(frame);
            return Some(Frame::SameAsPrevious);
        }
        let pixels = decode(stored)?;
        if self.enabled {
            self.last_bytes.clear();
            self.last_bytes.extend_from_slice(stored);
            self.last_frame = Some(frame);
        }
        Some(Frame::Decoded(pixels))
    }
}
