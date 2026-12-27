use crate::budget::whole;
use std::{
    ops::{Deref, Range},
    rc::Rc,
};

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub struct Reference {
    pub number: usize,
    pub generation: usize,
}

#[derive(Clone, Debug)]
pub struct Bytes<'a>(Storage<'a>);

const SHORT: usize = 22;

#[derive(Clone, Debug)]
enum Storage<'a> {
    File(&'a [u8]),
    Short([u8; SHORT], u8),
    Shared(Rc<Vec<u8>>),
    View(Rc<Vec<u8>>, Range<u32>),
}

impl<'a> Bytes<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self(Storage::File(data))
    }

    pub(crate) fn borrowed(&self) -> Option<&'a [u8]> {
        match &self.0 {
            Storage::File(data) => Some(data),
            Storage::Short(..) | Storage::Shared(..) | Storage::View(..) => None,
        }
    }

    pub(crate) fn owned(data: Vec<u8>) -> Self {
        Self(Storage::Shared(data.into()))
    }

    pub(crate) fn slice(&self, range: Range<usize>) -> Self {
        match &self.0 {
            Storage::File(data) => Self::new(&data[range]),
            _ => Self::copy(&self[range]),
        }
    }

    pub(crate) fn shared_slice(&self, range: Range<usize>) -> Self {
        let (data, offset) = match &self.0 {
            Storage::Shared(data) => (data, 0),
            Storage::View(data, span) => (data, span.start as usize),
            _ => return self.slice(range),
        };
        let part = &self[range.clone()];
        let Ok(end) = u32::try_from(offset + range.end) else { return Self::copy(part) };
        Self(Storage::View(data.clone(), (offset + range.start) as u32..end))
    }

    fn copy(data: &[u8]) -> Self {
        let mut short = [0; SHORT];
        if let Some(start) = short.get_mut(..data.len()) {
            start.copy_from_slice(data);
            Self(Storage::Short(short, data.len() as u8))
        } else {
            Self::owned(data.to_vec())
        }
    }

    pub(crate) fn utf8(self) -> Self {
        if str::from_utf8(&self).is_ok() {
            self
        } else {
            Self::owned(String::from_utf8_lossy(&self).into_owned().into_bytes())
        }
    }

    pub fn text(&self) -> &str {
        str::from_utf8(self).unwrap_or_default()
    }
}

impl Deref for Bytes<'_> {
    type Target = [u8];
    fn deref(&self) -> &[u8] {
        match &self.0 {
            Storage::File(data) => data,
            Storage::Short(data, count) => &data[..usize::from(*count)],
            Storage::Shared(data) => data,
            Storage::View(data, span) => &data[span.start as usize..span.end as usize],
        }
    }
}

pub(crate) type Pair<'a> = (Bytes<'a>, Object<'a>);

#[derive(Clone, Debug, Default)]
pub struct Dict<'a>(pub(crate) Rc<[Pair<'a>]>);

impl<'a> Dict<'a> {
    pub(crate) fn new(mut pairs: Vec<Pair<'a>>) -> Self {
        pairs.sort_by(|a, b| a.0.cmp(&b.0));
        pairs.dedup_by(|new, old| {
            if *new.0 != *old.0 {
                return false;
            }
            std::mem::swap(&mut old.1, &mut new.1);
            true
        });
        Self(pairs.into())
    }

    pub fn pairs(&self) -> &[Pair<'a>] {
        &self.0
    }

    pub fn get(&self, key: &str) -> Option<&Object<'a>> {
        let bytes = key.as_bytes();
        if self.0.len() <= 8 {
            self.0.iter().find(|p| &*p.0 == bytes).map(|p| &p.1)
        } else {
            self.0.binary_search_by(|p| p.0.cmp(bytes)).ok().map(|i| &self.0[i].1)
        }
    }
}

#[derive(Clone, Debug)]
pub struct Stream<'a> {
    pub dictionary: Dict<'a>,
    pub bytes: Bytes<'a>,
    pub offset: usize,
    pub reference: Reference,
}

#[derive(Clone, Debug, Default)]
pub enum Object<'a> {
    #[default]
    Null,
    Bool(bool),
    Number(f64),
    Name(Bytes<'a>),
    Word(Bytes<'a>),
    String(Bytes<'a>),
    Array(Rc<[Object<'a>]>),
    Dictionary(Dict<'a>),
    Stream(Rc<Stream<'a>>),
    Reference(Reference),
}

impl Object<'_> {
    pub fn number(&self) -> Option<f64> {
        if let Self::Number(x) = self { Some(*x) } else { None }
    }
    pub fn integer(&self) -> Option<i64> {
        whole(self.number()?, -(1 << 40), 1 << 40)
    }
    pub fn flag(&self) -> Option<bool> {
        if let Self::Bool(x) = self { Some(*x) } else { None }
    }
    pub fn name(&self) -> Option<&str> {
        if let Self::Name(x) = self { Some(x.text()) } else { None }
    }
    pub fn word(&self) -> Option<&str> {
        if let Self::Word(x) = self { Some(x.text()) } else { None }
    }
    pub fn string(&self) -> Option<&[u8]> {
        if let Self::String(x) = self { Some(x) } else { None }
    }
    pub fn reference(&self) -> Option<Reference> {
        if let Self::Reference(x) = self { Some(*x) } else { None }
    }

    pub(crate) fn weight(&self) -> usize {
        1 + match self {
            Self::Array(array) => array.iter().map(Self::weight).sum(),
            Self::Dictionary(dict) => dict.pairs().iter().map(|p| p.1.weight()).sum(),
            Self::String(bytes) => bytes.len() / 24,
            _ => 0,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn views_share_the_decoded_buffer_while_ordinary_objects_still_copy() {
        let bytes = Bytes::owned((0..100).collect());
        let table = bytes.shared_slice(10..80);
        let part = table.shared_slice(2..36);
        assert_eq!(part.as_ptr(), bytes[12..].as_ptr());
        assert_eq!(&*part, &bytes[12..46]);
        assert!(part.borrowed().is_none());
        let word = part.slice(1..5);
        assert!(matches!(word.0, Storage::Short(..)));
        assert_eq!(&*word.shared_slice(1..3), &[14, 15]);
        let copy = part.slice(1..32);
        assert_ne!(copy.as_ptr(), part[1..].as_ptr());
        assert_eq!(&*copy, &bytes[13..44]);
        assert_eq!(size_of::<Bytes<'_>>(), 24);
    }

    #[test]
    fn a_part_of_decoded_data_does_not_keep_all_of_it() {
        let data = Bytes::owned((0..100).collect());
        for range in [0..0, 3..25, 3..26, 0..100] {
            let part = data.slice(range.clone());
            assert!(part.iter().copied().eq(range.start as u8..range.end as u8));
            let Storage::Shared(data) = &data.0 else { panic!() };
            assert_eq!(Rc::strong_count(data), 1);
        }
        assert_eq!(size_of::<Object>(), 32);
    }
}
