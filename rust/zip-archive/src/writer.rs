use crate::deflate::{Deflater, Part, Stream};
use crate::{DIRECTORY_HEADER, Error, LOCAL_HEADER, crc32, put, put_end};
use std::io::{Seek, SeekFrom, Write};

const LARGE_END_OF_DIRECTORY: u32 = 0x0606_4b50;
const LARGE_END_LOCATOR: u32 = 0x0706_4b50;
const MEMBERS_IN_A_BATCH: usize = 1024;
const LIMIT: u64 = u32::MAX as u64;
const DEFLATED: u16 = 8;
const HIGHEST_LEVEL: u16 = 2;
const HIGHEST_LEVEL_AND_UTF8: u16 = 0x0802;

pub struct Writer<Output: Write + Seek> {
    output: Output,
    position: u64,
    entries: u64,
    directory: Vec<u8>,
    deflater: Deflater,
    input: Vec<u8>,
    members: Vec<Member>,
    archive: Vec<u8>,
    is_broken: bool,
}

struct Member {
    name: Vec<u8>,
    modified: u32,
    stream: Stream,
    checksum: u32,
    size: u64,
    compressed: u64,
    header: Option<u64>,
    end: usize,
    is_whole: bool,
}

impl<Output: Write + Seek> Writer<Output> {
    pub fn new(output: Output, threads: usize) -> Self {
        Self {
            output,
            position: 0,
            entries: 0,
            directory: Vec::new(),
            deflater: Deflater::new(threads),
            input: Vec::new(),
            members: Vec::new(),
            archive: Vec::new(),
            is_broken: false,
        }
    }

    pub fn begin(&mut self, name: &str, modified: u32) -> Result<(), Error> {
        self.end();
        if name.len() > usize::from(u16::MAX) {
            return Err(Error::SizeLimit);
        }
        if self.members.len() == MEMBERS_IN_A_BATCH {
            self.flush()?;
        }
        self.members.push(Member {
            name: name.as_bytes().to_vec(),
            modified,
            stream: Stream::new(self.entries + self.members.len() as u64),
            checksum: 0,
            size: 0,
            compressed: 0,
            header: None,
            end: self.input.len(),
            is_whole: false,
        });
        Ok(())
    }

    pub fn write(&mut self, mut bytes: &[u8]) -> Result<(), Error> {
        while !bytes.is_empty() {
            let room = self.deflater.batch_size().saturating_sub(self.input.len());
            if room == 0 {
                self.flush()?;
                continue;
            }
            let (now, later) = bytes.split_at(room.min(bytes.len()));
            let member = self.members.last_mut().ok_or(Error::Output)?;
            member.size += now.len() as u64;
            if member.size >= LIMIT {
                self.is_broken = true;
                return Err(Error::SizeLimit);
            }
            member.checksum = crc32(member.checksum, now);
            self.input.extend_from_slice(now);
            member.end = self.input.len();
            bytes = later;
        }
        Ok(())
    }

    pub fn finish(mut self) -> Result<Output, Error> {
        self.end();
        self.flush()?;
        let (start, size) = (self.position, self.directory.len() as u64);
        if start >= LIMIT || size >= LIMIT {
            return Err(Error::SizeLimit);
        }
        let mut end = std::mem::take(&mut self.directory);
        if self.entries >= u64::from(u16::MAX) {
            put(&mut end, LARGE_END_OF_DIRECTORY.to_le_bytes());
            put(&mut end, 44u64.to_le_bytes());
            put(&mut end, [45, 0, 45, 0]);
            put(&mut end, [0; 8]);
            for value in [self.entries, self.entries, size, start] {
                put(&mut end, value.to_le_bytes());
            }
            put(&mut end, LARGE_END_LOCATOR.to_le_bytes());
            put(&mut end, [0; 4]);
            put(&mut end, (start + size).to_le_bytes());
            put(&mut end, 1u32.to_le_bytes());
        }
        let entries = self.entries.min(u64::from(u16::MAX)) as u16;
        put_end(&mut end, entries, size as u32, start as u32);
        self.output.write_all(&end).map_err(|_| Error::Output)?;
        self.output.flush().map_err(|_| Error::Output)?;
        Ok(self.output)
    }

    fn end(&mut self) {
        if let Some(member) = self.members.last_mut() {
            member.is_whole = true;
        }
    }

    fn flush(&mut self) -> Result<(), Error> {
        if std::mem::replace(&mut self.is_broken, true) {
            return Err(Error::Output);
        }
        self.write_members()?;
        self.is_broken = false;
        Ok(())
    }

    fn write_members(&mut self) -> Result<(), Error> {
        let mut start = 0;
        let mut parts = Vec::with_capacity(self.members.len());
        for member in &mut self.members {
            parts.push(Part {
                stream: &mut member.stream,
                bytes: &self.input[start..member.end],
                is_whole: member.is_whole,
            });
            start = member.end;
        }
        let kept = parts.last().map_or(0, |part| part.bytes.len());
        self.deflater.run(&mut parts);

        self.archive.clear();
        for mut member in std::mem::take(&mut self.members) {
            let here = self.position + self.archive.len() as u64;
            let header = *member.header.get_or_insert(here);
            if header == here {
                if header >= LIMIT {
                    return Err(Error::SizeLimit);
                }
                put(&mut self.archive, LOCAL_HEADER.to_le_bytes());
                put(&mut self.archive, member.fields());
                self.archive.extend_from_slice(&member.name);
            }
            let bytes = &mut member.stream.output.bytes;
            member.compressed += bytes.len() as u64;
            self.archive.append(bytes);
            if !member.is_whole {
                let used = self.input.len() - kept + member.stream.drop_used();
                self.input.drain(..used);
                member.end = self.input.len();
                self.members.push(member);
                return self.write_archive();
            }
            if member.compressed >= LIMIT {
                return Err(Error::SizeLimit);
            }
            let sizes = member.sizes();
            if let Some(place) = header.checked_sub(self.position) {
                let place = place as usize + 14;
                self.archive[place..place + 12].copy_from_slice(&sizes);
            } else {
                self.replace(&sizes, header + 14)?;
            }
            self.entries += 1;
            put(&mut self.directory, DIRECTORY_HEADER.to_le_bytes());
            put(&mut self.directory, [0; 2]);
            put(&mut self.directory, member.fields());
            put(&mut self.directory, [0; 4]);
            put(
                &mut self.directory,
                u16::from(member.stream.is_text == Some(true)).to_le_bytes(),
            );
            put(&mut self.directory, [0; 4]);
            put(&mut self.directory, (header as u32).to_le_bytes());
            self.directory.extend_from_slice(&member.name);
        }
        self.input.clear();
        self.write_archive()
    }

    fn write_archive(&mut self) -> Result<(), Error> {
        self.output
            .write_all(&self.archive)
            .map_err(|_| Error::Output)?;
        self.position += self.archive.len() as u64;
        Ok(())
    }

    fn replace(&mut self, bytes: &[u8], place: u64) -> Result<(), Error> {
        let end = SeekFrom::Start(self.position);
        self.output
            .seek(SeekFrom::Start(place))
            .and_then(|_| self.output.write_all(bytes))
            .and_then(|()| self.output.seek(end))
            .map(|_| ())
            .map_err(|_| Error::Output)
    }
}

impl Member {
    fn sizes(&self) -> [u8; 12] {
        let mut sizes = [0; 12];
        sizes[..4].copy_from_slice(&self.checksum.to_le_bytes());
        sizes[4..8].copy_from_slice(&(self.compressed as u32).to_le_bytes());
        sizes[8..].copy_from_slice(&(self.size as u32).to_le_bytes());
        sizes
    }

    fn fields(&self) -> [u8; 26] {
        let flags = if self.name.is_ascii() {
            HIGHEST_LEVEL
        } else {
            HIGHEST_LEVEL_AND_UTF8
        };
        let mut fields = [0; 26];
        fields[0] = 20;
        fields[2..4].copy_from_slice(&flags.to_le_bytes());
        fields[4..6].copy_from_slice(&DEFLATED.to_le_bytes());
        fields[6..10].copy_from_slice(&self.modified.to_le_bytes());
        fields[10..22].copy_from_slice(&self.sizes());
        fields[22..24].copy_from_slice(&(self.name.len() as u16).to_le_bytes());
        fields
    }
}
