#![forbid(unsafe_code)]

use std::{
    cell::Cell,
    env, fs,
    io::{self, BufWriter, Write},
    time::Instant,
};
use telegram_pdf::{
    Dict, File, MAX_PIXELS, Unpack,
    budget::Budget,
    font::{FontSource, Style},
};

struct Source<'a>(&'a [u8]);
impl FontSource for Source<'_> {
    fn replacements(&self, _: Style) -> Vec<&[u8]> {
        vec![self.0]
    }
    fn decode(&self, id: u32, bytes: &[u8]) -> Option<String> {
        if id == 0x8000_0632 && bytes.is_ascii() { String::from_utf8(bytes.to_vec()).ok() } else { None }
    }
}
impl Unpack for Source<'_> {
    fn unpack(
        &self,
        name: &str,
        bytes: &[u8],
        dict: &Dict<'_>,
        limit: usize,
        budget: &mut Budget<'_>,
    ) -> Option<Vec<u8>> {
        ().unpack(name, bytes, dict, limit, budget)
    }
}

fn size(input: &mut &[u8]) -> io::Result<usize> {
    input
        .split_off(..4)
        .and_then(|b| b.try_into().ok())
        .map(|n| u32::from_le_bytes(n) as usize)
        .ok_or(io::ErrorKind::UnexpectedEof.into())
}
fn read<'a>(input: &mut &'a [u8]) -> io::Result<&'a [u8]> {
    let n = size(input)?;
    input.split_off(..n).ok_or(io::ErrorKind::UnexpectedEof.into())
}
fn main() -> io::Result<()> {
    let mut args = env::args_os().skip(1);
    let bytes = fs::read(args.next().ok_or(io::ErrorKind::InvalidInput)?)?;
    let mut out = args.next().map(fs::File::create).transpose()?.map(BufWriter::new);
    let mut input = &bytes[..];
    let source = Source(read(&mut input)?);
    while !input.is_empty() {
        let index = size(&mut input)?;
        let (width, height) = (size(&mut input)?, size(&mut input)?);
        let (work, held, stop) = (size(&mut input)?, size(&mut input)?, size(&mut input)?);
        let pdf = read(&mut input)?;
        let polls = Cell::new(0);
        let cancel = || {
            polls.set(polls.get() + 1);
            polls.get() == stop
        };
        let mut doc = File::with_options(pdf, &|| false, &source);
        let start = Instant::now();
        let result = doc.as_mut().and_then(|file| {
            let text = width == u32::MAX as usize;
            if index >= file.pages.len() || (!text && (height == 0 || width == 0 || width > MAX_PIXELS / height)) {
                return None;
            }
            file.budget = Budget::new(work, &cancel);
            let _lock = file.budget.hold(held);
            if text {
                file.extract_text(index, &source).map(String::into_bytes)
            } else {
                file.paint(index, width, height, &source)
            }
        });
        let ns = start.elapsed().as_nanos();
        let (pages, left, data) = doc.as_ref().map_or((u32::MAX, u32::MAX, u32::MAX), |f| {
            (f.pages.len() as u32, f.budget.left() as u32, f.budget.data() as u32)
        });
        let len = result.as_ref().map_or(u32::MAX, |b| b.len() as u32);
        let bytes = result.as_deref().unwrap_or_default();
        if let Some(out) = out.as_mut() {
            for value in [20 + bytes.len() as u32, pages, left, data, polls.get() as u32, len] {
                out.write_all(&value.to_le_bytes())?;
            }
            out.write_all(bytes)?;
        } else {
            println!("{ns} {len} {} {left}", bytes.iter().map(|&n| u64::from(n)).sum::<u64>());
        }
    }
    if let Some(mut out) = out {
        out.flush()?;
    }
    Ok(())
}
