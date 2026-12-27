#![forbid(unsafe_code)]

use std::io::{self, Read, Write};
use std::time::Instant;
use telegram_screen_examples::{MAX_SOURCE_BYTES, MAX_SOURCES, Scan, Vocabulary, scan};

const MAX_FRAME: usize = MAX_SOURCE_BYTES + 1_048_576;

fn invalid() -> io::Error {
    io::Error::new(
        io::ErrorKind::InvalidData,
        "invalid examples comparison packet",
    )
}

struct Decoder<'a>(&'a [u8]);

impl<'a> Decoder<'a> {
    fn word(&mut self) -> io::Result<usize> {
        let (word, rest) = self.0.split_first_chunk::<4>().ok_or_else(invalid)?;
        self.0 = rest;
        Ok(u32::from_le_bytes(*word) as usize)
    }

    fn strings(&mut self, maximum: usize) -> io::Result<Vec<&'a str>> {
        let count = self.word()?;
        if count > maximum || count > self.0.len() / 4 {
            return Err(invalid());
        }
        let mut strings = Vec::with_capacity(count);
        for _ in 0..count {
            let length = self.word()?;
            let (content, rest) = self.0.split_at_checked(length).ok_or_else(invalid)?;
            strings.push(str::from_utf8(content).map_err(|_| invalid())?);
            self.0 = rest;
        }
        Ok(strings)
    }
}

fn read_frame(from: &mut impl Read, buf: &mut Vec<u8>) -> io::Result<bool> {
    let mut header = [0; 4];
    if from.read(&mut header[..1])? == 0 {
        return Ok(false);
    }
    from.read_exact(&mut header[1..])?;
    let length = u32::from_le_bytes(header) as usize;
    if length > MAX_FRAME {
        return Err(invalid());
    }
    buf.resize(length, 0);
    from.read_exact(buf)?;
    Ok(true)
}

fn word(output: &mut Vec<u8>, value: u32) {
    output.extend(value.to_le_bytes());
}

fn answer(scan: Scan, output: &mut Vec<u8>) {
    word(output, scan.keys.len() as u32);
    for key in &scan.keys {
        word(output, key.len() as u32);
        output.extend(key.as_bytes());
    }
    word(output, scan.screens.len() as u32);
    for screen in scan.screens {
        word(output, u32::from(screen.swift_only));
        word(output, screen.uses.len() as u32);
        for usage in &scan.uses[screen.uses] {
            word(output, usage.key);
            word(output, usage.first.number);
            word(output, usage.first.bytes.start);
            word(output, usage.first.bytes.end);
            word(output, usage.count);
        }
        word(output, screen.fallback.len() as u32);
        for line in &scan.fallback[screen.fallback] {
            word(output, line.number);
            word(output, line.bytes.start);
            word(output, line.bytes.end);
        }
    }
}

fn main() -> io::Result<()> {
    let mut input = io::stdin().lock();
    let mut output = io::stdout().lock();
    let mut registry = Vec::new();
    if !read_frame(&mut input, &mut registry)? {
        return Err(invalid());
    }
    let mut decoder = Decoder(&registry);
    let vocabulary = Vocabulary::new(decoder.strings(32_768)?, decoder.strings(8_192)?);
    if !decoder.0.is_empty() {
        return Err(invalid());
    }
    output.write_all(&[1])?;
    output.flush()?;
    let mut request = Vec::new();
    let mut response = Vec::new();
    while read_frame(&mut input, &mut request)? {
        let mut decoder = Decoder(&request);
        let sources = decoder.strings(MAX_SOURCES)?;
        if !decoder.0.is_empty() {
            return Err(invalid());
        }
        let start = Instant::now();
        let result = scan(&sources, &vocabulary).ok_or_else(invalid)?;
        let nanos = u64::try_from(start.elapsed().as_nanos()).map_err(|_| invalid())?;
        response.clear();
        response.extend(nanos.to_le_bytes());
        answer(result, &mut response);
        let length = u32::try_from(response.len()).map_err(|_| invalid())?;
        output.write_all(&length.to_le_bytes())?;
        output.write_all(&response)?;
        output.flush()?;
    }
    Ok(())
}
