use crate::Bzip2Decoder;
use crate::ahead::{self, Ahead};
use PatchError::Damaged;
use std::io::{self, Write};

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

struct Section<'a> {
    bytes: &'a [u8],
    compressed: bool,
    decoder: Option<Bzip2Decoder<'a>>,
    ahead: Option<&'a Ahead<'a>>,
}

impl Section<'_> {
    fn read(&mut self, out: &mut [u8]) -> Result<()> {
        if self.compressed {
            if self.decoder.is_none() {
                let mut decoder = Bzip2Decoder::new(self.bytes).map_err(|_| Damaged)?;
                decoder.ahead = self.ahead;
                self.decoder = Some(decoder);
            }
            self.decoder
                .as_mut()
                .ok_or(Damaged)?
                .read_exact(out)
                .map_err(|_| Damaged)
        } else {
            let (chunk, rest) = self.bytes.split_at_checked(out.len()).ok_or(Damaged)?;
            out.copy_from_slice(chunk);
            self.bytes = rest;
            Ok(())
        }
    }
}

pub struct BinaryPatch<'a> {
    new_size: usize,
    control: Section<'a>,
    difference: Section<'a>,
    extra: Section<'a>,
}

impl<'a> BinaryPatch<'a> {
    pub fn new(bytes: &'a [u8], maximum_size: usize) -> Result<Self> {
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
        let section = |bytes| Section {
            bytes,
            compressed,
            decoder: None,
            ahead: None,
        };
        Ok(Self {
            new_size,
            control: section(control),
            difference: section(difference),
            extra: section(extra),
        })
    }

    pub fn new_size(&self) -> usize {
        self.new_size
    }

    pub fn apply(self, old: &[u8], writer: impl Write) -> Result<()> {
        let threads = ahead::threads(self.new_size);
        let packed = |section: &Section<'a>| section.compressed.then_some(section.bytes);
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
        let mut filled = 0;
        let mut remaining = self.new_size;
        let mut place = 0i64;
        while remaining != 0 {
            let mut record = [0; 24];
            self.control.read(&mut record)?;
            let add = offset(&record[..8])?;
            let copy = offset(&record[8..16])?;
            let seek = offset(&record[16..])?;
            let next = place
                .checked_add(add)
                .and_then(|v| v.checked_add(seek))
                .ok_or(Damaged)?;
            let add = usize::try_from(add).map_err(|_| Damaged)?;
            let copy = usize::try_from(copy).map_err(|_| Damaged)?;
            remaining = remaining
                .checked_sub(add)
                .and_then(|n| n.checked_sub(copy))
                .ok_or(Damaged)?;
            for (mut left, section, diff) in [
                (add, &mut self.difference, true),
                (copy, &mut self.extra, false),
            ] {
                while left != 0 {
                    let n = left.min(chunk.len() - filled);
                    let part = &mut chunk[filled..filled + n];
                    section.read(part)?;
                    if diff {
                        add_old(part, old, place);
                        place += n as i64;
                    }
                    filled += n;
                    left -= n;
                    if filled == chunk.len() {
                        writer.write_all(&chunk).map_err(PatchError::Write)?;
                        filled = 0;
                    }
                }
            }
            place = next;
        }
        writer
            .write_all(&chunk[..filled])
            .map_err(PatchError::Write)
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
