#[derive(Clone, Copy)]
pub struct Picture<'a> {
    pub(crate) width: usize,
    pub(crate) height: usize,
    pub(crate) rgba: &'a [[u8; 4]],
}

impl<'a> Picture<'a> {
    pub fn new(width: usize, height: usize, rgba: &'a [u8]) -> Option<Self> {
        let (rgba, rest) = rgba.as_chunks();
        let is_whole = rest.is_empty() && width > 0 && width.checked_mul(height) == Some(rgba.len());
        (is_whole && height > 0).then_some(Self { width, height, rgba })
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Image {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u8>,
}
