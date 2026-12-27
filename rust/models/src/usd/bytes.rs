use std::borrow::Cow;
use std::ops::{Deref, Range};
use std::rc::Rc;

#[derive(Clone)]
pub struct Bytes<'a> {
    whole: Rc<Cow<'a, [u8]>>,
    range: Range<usize>,
}

impl<'a> Bytes<'a> {
    pub fn new(whole: impl Into<Cow<'a, [u8]>>) -> Bytes<'a> {
        let whole = whole.into();
        Bytes { range: 0..whole.len(), whole: Rc::new(whole) }
    }

    pub fn part(&self, range: Range<usize>) -> Bytes<'a> {
        let start = self.range.start;
        Bytes { whole: Rc::clone(&self.whole), range: start + range.start..start + range.end }
    }
}

impl Deref for Bytes<'_> {
    type Target = [u8];

    fn deref(&self) -> &[u8] {
        &self.whole[self.range.clone()]
    }
}
