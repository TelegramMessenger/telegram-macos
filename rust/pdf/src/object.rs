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

#[derive(Clone, Debug)]
enum Storage<'a> {
    File(&'a [u8]),
    Shared(Rc<Vec<u8>>, Range<u32>),
}

impl<'a> Bytes<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self(Storage::File(data))
    }

    pub(crate) fn owned(data: Vec<u8>) -> Self {
        let end = data.len() as u32;
        Self(Storage::Shared(data.into(), 0..end))
    }

    pub(crate) fn slice(&self, range: Range<usize>) -> Self {
        match &self.0 {
            Storage::File(data) => Self::new(&data[range]),
            Storage::Shared(data, old) => {
                Self(Storage::Shared(data.clone(), old.start + range.start as u32..old.start + range.end as u32))
            }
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
            Storage::Shared(data, range) => &data[range.start as usize..range.end as usize],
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
