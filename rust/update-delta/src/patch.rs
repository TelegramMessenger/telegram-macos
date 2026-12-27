use crate::Bzip2Decoder;
use crate::ahead::{self, Ahead};
use PatchError::Damaged;
use std::io::{self, Write};
use std::sync::Arc;

#[derive(Debug)]
pub enum PatchError {
    Damaged,
    Write(io::Error),
}

type Result<T> = std::result::Result<T, PatchError>;

fn offset(bytes: &[u8]) -> Result<i64> {
    let value = i64::from_le_bytes(bytes.try_into().map_err(|_| Damaged)?);
    Ok(if value < 0 {
        -(value & i64::MAX)
    } else {
        value
    })
}

struct Section<'a, B> {
    bytes: B,
    start: usize,
    compressed: bool,
    decoder: Option<Bzip2Decoder<'a, B>>,
    ahead: Option<&'a Ahead<'a>>,
}

impl<B: AsRef<[u8]> + Clone> Section<'_, B> {
    fn read(&mut self, out: &mut [u8]) -> Result<()> {
        if out.is_empty() {
            return Ok(());
        }
        if self.compressed {
            if self.decoder.is_none() {
                let mut decoder = Bzip2Decoder::new(self.bytes.clone()).map_err(|_| Damaged)?;
                decoder.ahead = self.ahead;
                self.decoder = Some(decoder);
            }
            self.decoder
                .as_mut()
                .ok_or(Damaged)?
                .read_exact(out)
                .map_err(|_| Damaged)
        } else {
            let rest = &self.bytes.as_ref()[self.start..];
            out.copy_from_slice(rest.get(..out.len()).ok_or(Damaged)?);
            self.start += out.len();
            Ok(())
        }
    }
}

pub struct BinaryPatch<'a, B = &'a [u8]> {
    new_size: usize,
    remaining: usize,
    add: usize,
    copy: usize,
    place: i64,
    next: i64,
    control: Section<'a, B>,
    difference: Section<'a, B>,
    extra: Section<'a, B>,
}

impl BinaryPatch<'_, Arc<[u8]>> {
    pub fn owned(bytes: &[u8], maximum_size: usize) -> Result<Self> {
        Self::split(bytes, maximum_size)
    }
}

impl<B: AsRef<[u8]> + Clone> BinaryPatch<'_, B> {
    fn split<'b>(bytes: &'b [u8], maximum_size: usize) -> Result<Self>
    where
        B: From<&'b [u8]>,
    {
        let (header, body) = bytes.split_at_checked(32).ok_or(Damaged)?;
        let compressed = match &header[..8] {
            b"BSDIFF40" => true,
            b"BSDIFN40" => false,
            _ => return Err(Damaged),
        };
        let size = |part| usize::try_from(offset(part)?).map_err(|_| Damaged);
        let (control, rest) = body
            .split_at_checked(size(&header[8..16])?)
            .ok_or(Damaged)?;
        let (difference, extra) = rest
            .split_at_checked(size(&header[16..24])?)
            .ok_or(Damaged)?;
        let new_size = size(&header[24..])?;
        if new_size > maximum_size {
            return Err(Damaged);
        }
        let section = |bytes: &'b [u8]| Section {
            bytes: bytes.into(),
            start: 0,
            compressed,
            decoder: None,
            ahead: None,
        };
        Ok(Self {
            new_size,
            remaining: new_size,
            add: 0,
            copy: 0,
            place: 0,
            next: 0,
            control: section(control),
            difference: section(difference),
            extra: section(extra),
        })
    }

    pub fn new_size(&self) -> usize {
        self.new_size
    }

    fn read_record(&mut self) -> Result<()> {
        if self.remaining == 0 {
            return Err(Damaged);
        }
        let mut record = [0; 24];
        self.control.read(&mut record)?;
        let add = offset(&record[..8])?;
        let copy = offset(&record[8..16])?;
        let seek = offset(&record[16..])?;
        self.place = self.next;
        self.next = self
            .place
            .checked_add(add)
            .and_then(|v| v.checked_add(seek))
            .ok_or(Damaged)?;
        let add = usize::try_from(add).map_err(|_| Damaged)?;
        let copy = usize::try_from(copy).map_err(|_| Damaged)?;
        self.remaining = self
            .remaining
            .checked_sub(add)
            .and_then(|n| n.checked_sub(copy))
            .ok_or(Damaged)?;
        (self.add, self.copy) = (add, copy);
        Ok(())
    }

    pub fn read(&mut self, old: &[u8], mut output: &mut [u8]) -> Result<()> {
        while !output.is_empty() {
            if self.add == 0 && self.copy == 0 {
                self.read_record()?;
            }
            let (part, rest) = output.split_at_mut(self.add.min(output.len()));
            self.difference.read(part)?;
            add_old(part, old, self.place);
            self.place += part.len() as i64;
            self.add -= part.len();
            let (part, rest) = rest.split_at_mut(self.copy.min(rest.len()));
            self.extra.read(part)?;
            self.copy -= part.len();
            output = rest;
        }
        Ok(())
    }
}

impl<'a> BinaryPatch<'a> {
    pub fn new(bytes: &'a [u8], maximum_size: usize) -> Result<Self> {
        Self::split(bytes, maximum_size)
    }

    pub fn apply(self, old: &[u8], writer: impl Write) -> Result<()> {
        let threads = ahead::threads(self.new_size);
        let packed = |section: &Section<'a, &'a [u8]>| section.compressed.then_some(section.bytes);
        let (difference, extra) = (packed(&self.difference), packed(&self.extra));
        ahead::with(difference, threads, threads, |difference| {
            ahead::with(extra, threads, threads, |extra| {
                let mut patch: BinaryPatch = self;
                patch.difference.ahead = difference;
                patch.extra.ahead = extra;
                patch.write(old, writer)
            })
        })
    }

    fn write(mut self, old: &[u8], mut writer: impl Write) -> Result<()> {
        let mut chunk = vec![0; self.new_size.min(1 << 20)];
        let mut left = self.new_size;
        while left != 0 {
            let part = &mut chunk[..left.min(1 << 20)];
            self.read(old, part)?;
            writer.write_all(part).map_err(PatchError::Write)?;
            left -= part.len();
        }
        Ok(())
    }
}

fn add_old(out: &mut [u8], old: &[u8], place: i64) {
    if place <= -(out.len() as i64) || place >= old.len() as i64 {
        return;
    }
    let start = (-place).max(0) as usize;
    for (byte, &base) in out[start..].iter_mut().zip(&old[place.max(0) as usize..]) {
        *byte = byte.wrapping_add(base);
    }
}
