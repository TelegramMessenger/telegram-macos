use crate::Error;

#[derive(Clone)]
pub struct Cursor<'a> {
    pub bytes: &'a [u8],
    pub end: usize,
    pub offset: usize,
}

impl<'a> Cursor<'a> {
    pub fn new(bytes: &'a [u8], offset: usize) -> Cursor<'a> {
        Cursor { bytes, end: bytes.len().max(offset).min(bytes.len()), offset }
    }

    pub fn at(bytes: &'a [u8], offset: u64) -> Result<Cursor<'a>, Error> {
        if offset > bytes.len() as u64 {
            return Err(Error::Malformed);
        }
        Ok(Cursor::new(bytes, offset as usize))
    }

    pub fn remaining(&self) -> usize {
        self.end.saturating_sub(self.offset)
    }

    pub fn advance(&mut self, count: usize) -> Result<&'a [u8], Error> {
        if count > self.remaining() {
            return Err(Error::Malformed);
        }
        let slice = &self.bytes[self.offset..self.offset + count];
        self.offset += count;
        Ok(slice)
    }

    pub fn u8(&mut self) -> Result<u8, Error> {
        Ok(self.advance(1)?[0])
    }

    pub fn u32(&mut self) -> Result<u32, Error> {
        let bytes = self.advance(4)?;
        Ok(u32::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]))
    }

    pub fn u64(&mut self) -> Result<u64, Error> {
        let bytes = self.advance(8)?;
        Ok(u64::from_le_bytes([bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7]]))
    }

    pub fn unsigned(&mut self, width: usize) -> Result<u64, Error> {
        let bytes = self.advance(width)?;
        Ok(bytes.iter().rev().fold(0u64, |value, &byte| value << 8 | u64::from(byte)))
    }

    pub fn count(&mut self, at_most: usize) -> Result<usize, Error> {
        let value = self.u64()?;
        if value > at_most as u64 {
            return Err(Error::TooComplex);
        }
        Ok(value as usize)
    }
}
