use crate::bytes::Reader;
use std::slice;

pub trait Record<'a>: Copy {
    #[doc(hidden)]
    fn next_from(bytes: &mut &'a [u8]) -> Option<Self>;
}

pub(crate) fn take<'a, T>(bytes: &mut &'a [u8], read: impl FnOnce(&mut Reader<'a>) -> Option<T>) -> Option<T> {
    let mut reader = Reader::new(bytes);
    let value = read(&mut reader);
    *bytes = reader.rest();
    value
}

#[derive(Clone, Debug)]
enum Source<'a, T> {
    List(slice::Iter<'a, T>),
    Bytes(&'a [u8], usize),
}

#[derive(Clone, Debug)]
pub struct Records<'a, T>(Source<'a, T>);

impl<'a, T: Record<'a>> Records<'a, T> {
    pub(crate) fn list(records: &'a [T]) -> Self {
        Self(Source::List(records.iter()))
    }

    pub(crate) fn read(
        reader: &mut Reader<'a>,
        most: usize,
        least_size: usize,
        mut accepts: impl FnMut(&T) -> bool,
    ) -> Option<Self> {
        let count = reader.integer()? as usize;
        let mut bytes = reader.rest();
        if count > most || count > bytes.len() / least_size {
            return None;
        }
        let records = Self(Source::Bytes(bytes, count));
        for _ in 0..count {
            T::next_from(&mut bytes).filter(&mut accepts)?;
        }
        *reader = Reader::new(bytes);
        Some(records)
    }
}

impl<'a, T: Record<'a>> Iterator for Records<'a, T> {
    type Item = T;

    fn next(&mut self) -> Option<T> {
        match &mut self.0 {
            Source::List(records) => records.next().copied(),
            Source::Bytes(bytes, count) => {
                *count = count.checked_sub(1)?;
                T::next_from(bytes)
            }
        }
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        let count = match &self.0 {
            Source::List(records) => records.len(),
            Source::Bytes(_, count) => *count,
        };
        (count, Some(count))
    }
}

impl<'a, T: Record<'a>> ExactSizeIterator for Records<'a, T> {}
