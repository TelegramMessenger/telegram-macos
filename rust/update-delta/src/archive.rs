use crate::{
    Bzip2Decoder, DeltaLimits, ahead,
    table::{Node, Table},
};
use std::{
    collections::HashSet,
    io::{self, Write},
    ops::{Deref, Range},
};

#[derive(Debug, Eq, PartialEq)]
pub struct DeltaFailure(pub Vec<u8>);

impl From<&str> for DeltaFailure {
    fn from(message: &str) -> Self {
        Self(message.as_bytes().to_vec())
    }
}

impl std::fmt::Display for DeltaFailure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&String::from_utf8_lossy(&self.0))
    }
}

impl std::error::Error for DeltaFailure {}

type Result<T> = std::result::Result<T, DeltaFailure>;

fn failure(before: &str, path: &[u8], after: &str) -> DeltaFailure {
    DeltaFailure([before.as_bytes(), path, after.as_bytes()].concat())
}

const MALFORMED: &str = "the delta's table of contents is malformed";
const BAD_HEADER: &str = "the delta has a malformed header";
const BAD_NAME: &str = "the delta has an unsupported entry name";
const BAD_PATH: &str = "the delta has an unsafe entry path";
const BAD_MODE: &str = "the delta has an unsupported mode";
const BAD_ENTRY: &str = "the delta has an unsupported entry";
const BAD_CHECKSUM: &str = "the delta has an unsupported checksum";
const INCOMPLETE: &str = "the delta has incomplete data";
const OUT_OF_BOUNDS: &str = "the delta's data is out of bounds";
const VERSION: &str = "unsupported delta version";

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Kind {
    File,
    Folder,
    Link,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum Encoding {
    #[default]
    Stored,
    Bzip2,
    Zlib,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Style {
    Sha1,
    Sha256,
    Sha512,
}

impl Style {
    pub fn size(self) -> usize {
        match self {
            Self::Sha1 => 20,
            Self::Sha256 => 32,
            Self::Sha512 => 64,
        }
    }
}

pub struct Data<'a> {
    pub range: Range<usize>,
    pub size: usize,
    pub encoding: Encoding,
    pub archived: Option<(Style, &'a [u8])>,
    pub extracted: (Style, &'a [u8]),
}

struct Checksum {
    style: Style,
    start: usize,
}

struct Contents {
    range: Range<usize>,
    size: usize,
    encoding: Encoding,
    archived: Option<Checksum>,
    extracted: Checksum,
}

#[derive(Default)]
struct Metadata {
    path: Range<usize>,
    target: Option<Range<usize>>,
    contents: Option<Contents>,
    mode: Option<u16>,
    permissions: Option<u16>,
    removes: bool,
    extracts: bool,
    patches: bool,
}

impl Metadata {
    fn only_removes(&self) -> bool {
        self.removes && !self.extracts && !self.patches && self.permissions.is_none()
    }
}

pub struct DeltaTable {
    heap: usize,
    arena: Vec<u8>,
    entries: Vec<(Kind, Metadata)>,
    pub before: [u8; 40],
    pub after: [u8; 40],
}

pub struct DeltaArchive<'a> {
    heap: &'a [u8],
    table: DeltaTable,
}

impl Deref for DeltaArchive<'_> {
    type Target = DeltaTable;

    fn deref(&self) -> &DeltaTable {
        &self.table
    }
}

pub struct Entry<'a> {
    table: &'a DeltaTable,
    heap: &'a [u8],
    metadata: &'a Metadata,
    pub kind: Kind,
}

struct Output<'a> {
    bytes: &'a mut Vec<u8>,
    size: usize,
    overflow: bool,
}

impl Write for Output<'_> {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        if bytes.len() > self.size - self.bytes.len() {
            self.overflow = true;
            return Err(io::ErrorKind::InvalidData.into());
        }
        self.bytes.extend_from_slice(bytes);
        Ok(bytes.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

fn expand_zlib(
    bytes: &[u8],
    size: usize,
    output: &mut Vec<u8>,
    mut inflate: impl FnMut(&[u8], usize, &mut dyn Write) -> bool,
) -> bool {
    let mut sink = Output {
        bytes: output,
        size,
        overflow: false,
    };
    inflate(bytes, size, &mut sink) && !sink.overflow && sink.bytes.len() == size
}

fn with_bzip2(bytes: &[u8], size: usize, read: impl FnOnce(&mut Bzip2Decoder) -> bool) -> bool {
    let threads = ahead::threads(size);
    ahead::with(Some(bytes), threads, threads, |ahead| {
        let Ok(mut decoder) = Bzip2Decoder::new(bytes) else {
            return false;
        };
        decoder.ahead = ahead;
        read(&mut decoder) && decoder.finish().is_ok()
    })
}

pub fn read_bzip2(bytes: &[u8], output: &mut [u8]) -> bool {
    with_bzip2(bytes, output.len(), |decoder| {
        decoder.read_exact(output).is_ok()
    })
}

fn expand_bzip2(bytes: &[u8], size: usize, output: &mut Vec<u8>) -> bool {
    with_bzip2(bytes, size, |decoder| {
        while output.len() < size {
            let start = output.len();
            output.resize(size.min(start + (1 << 16)), 0);
            if decoder.read_exact(&mut output[start..]).is_err() {
                return false;
            }
        }
        true
    })
}

impl<'a> Entry<'a> {
    pub fn path(&self) -> &'a [u8] {
        &self.table.arena[self.metadata.path.clone()]
    }
    pub fn target(&self) -> Option<&'a [u8]> {
        self.metadata.target.clone().map(|r| &self.table.arena[r])
    }
    pub fn mode(&self) -> Option<u16> {
        self.metadata.mode
    }
    pub fn permissions(&self) -> Option<u16> {
        self.metadata.permissions
    }
    pub fn removes(&self) -> bool {
        self.metadata.removes
    }
    pub fn extracts(&self) -> bool {
        self.metadata.extracts
    }
    pub fn patches(&self) -> bool {
        self.metadata.patches
    }
    pub fn only_removes(&self) -> bool {
        self.metadata.only_removes()
    }
    pub fn data(&self) -> Option<Data<'a>> {
        let data = self.metadata.contents.as_ref()?;
        let checksum = |checksum: &Checksum| {
            let bytes = &self.table.arena[checksum.start..][..checksum.style.size()];
            (checksum.style, bytes)
        };
        Some(Data {
            range: data.range.clone(),
            size: data.size,
            encoding: data.encoding,
            archived: data.archived.as_ref().map(checksum),
            extracted: checksum(&data.extracted),
        })
    }
    pub fn size(&self) -> Option<usize> {
        self.metadata.contents.as_ref().map(|data| data.size)
    }
    pub fn encoding(&self) -> Option<Encoding> {
        self.metadata.contents.as_ref().map(|data| data.encoding)
    }

    pub fn contents<'b, D: AsRef<[u8]>>(
        &'b self,
        scratch: &'b mut Vec<u8>,
        inflate: impl FnMut(&[u8], usize, &mut dyn Write) -> bool,
        mut hash: impl FnMut(Style, &[u8]) -> D,
    ) -> Result<&'b [u8]> {
        let Some(data) = self.data() else {
            return Ok(&[]);
        };
        let mut matches = |(style, expected): (Style, &[u8]), input: &[u8]| {
            hash(style, input).as_ref() == expected
        };
        let packed = self
            .heap
            .get(data.range.clone())
            .ok_or_else(|| DeltaFailure::from(OUT_OF_BOUNDS))?;
        if let Some(checksum) = data.archived
            && !matches(checksum, packed)
        {
            return Err(failure(
                "",
                self.path(),
                " doesn't match its archived checksum",
            ));
        }
        scratch.clear();
        let output = match data.encoding {
            Encoding::Stored if packed.len() == data.size => packed,
            Encoding::Zlib if expand_zlib(packed, data.size, scratch, inflate) => {
                scratch.as_slice()
            }
            Encoding::Bzip2 if expand_bzip2(packed, data.size, scratch) => scratch.as_slice(),
            _ => return Err(failure("can't decompress ", self.path(), "")),
        };
        if !matches(data.extracted, output) {
            return Err(failure("", self.path(), " doesn't match its checksum"));
        }
        Ok(output)
    }
}

fn number(bytes: &[u8], radix: u64) -> Option<u64> {
    if bytes.is_empty() {
        return None;
    }
    bytes.iter().try_fold(0u64, |n, &b| {
        let digit = u64::from(b.checked_sub(b'0')?);
        if digit >= radix {
            return None;
        }
        n.checked_mul(radix)?.checked_add(digit)
    })
}

fn base64(text: &[u8], decoded: &mut Vec<u8>) -> Result<()> {
    let mut buffer = 0u32;
    let mut bits = 0;
    let mut padded = false;
    for &byte in text {
        let value = match byte {
            b' ' | b'\t' | b'\r' | b'\n' => continue,
            b'=' => {
                padded = true;
                continue;
            }
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            _ => return Err(BAD_NAME.into()),
        };
        if padded {
            return Err(BAD_NAME.into());
        }
        buffer = buffer << 6 | u32::from(value);
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            let byte = (buffer >> bits) as u8;
            if byte == 0 {
                return Err(BAD_NAME.into());
            }
            decoded.push(byte);
        }
    }
    Ok(())
}

fn checksum(node: Node, arena: &mut Vec<u8>) -> Result<Checksum> {
    let style = match node.attribute() {
        Some(b"sha1") => Style::Sha1,
        Some(b"sha256") => Style::Sha256,
        Some(b"sha512") => Style::Sha512,
        _ => return Err(BAD_CHECKSUM.into()),
    };
    let text = node.trimmed();
    if text.len() != style.size() * 2 {
        return Err(BAD_CHECKSUM.into());
    }
    let start = arena.len();
    let digit = |b: u8| (b as char).to_digit(16).ok_or(BAD_CHECKSUM);
    for &[a, b] in text.as_chunks::<2>().0 {
        arena.push((digit(a)? << 4 | digit(b)?) as u8);
    }
    Ok(Checksum { style, start })
}

fn attributes(root: Node) -> Result<([u8; 40], [u8; 40])> {
    let mut supported = false;
    let mut before = None;
    let mut after = None;
    for subdoc in root.children().filter(|node| {
        node.name() == b"subdoc" && node.attribute() == Some(b"binary-delta-attributes")
    }) {
        for node in subdoc.children() {
            match node.name() {
                b"major-version" => {
                    if number(node.trimmed(), 10) != Some(2) {
                        return Err(VERSION.into());
                    }
                    supported = true;
                }
                b"before-tree-sha1" => {
                    if let Ok(value) = node.trimmed().try_into() {
                        before = Some(value)
                    }
                }
                b"after-tree-sha1" => {
                    if let Ok(value) = node.trimmed().try_into() {
                        after = Some(value)
                    }
                }
                _ => (),
            }
        }
    }
    if !supported {
        return Err(VERSION.into());
    }
    before
        .zip(after)
        .ok_or_else(|| "the delta has no tree hashes".into())
}

impl<'a> DeltaArchive<'a> {
    pub fn open(
        bytes: &'a [u8],
        limits: DeltaLimits,
        inflate: impl FnMut(&[u8], usize, &mut dyn Write) -> bool,
    ) -> Result<Self> {
        let limits = limits.bounded();
        if bytes.len() > 256 << 20 {
            return Err("the delta is too large".into());
        }
        if bytes.len() < 28 || !bytes.starts_with(b"xar!") {
            return Err("the delta is not a xar archive".into());
        }
        let header = u16::from_be_bytes([bytes[4], bytes[5]]) as usize;
        let length = |part: &[u8]| {
            let n = u64::from_be_bytes(part.try_into().map_err(|_| BAD_HEADER)?);
            usize::try_from(n).map_err(|_| BAD_HEADER)
        };
        let packed = length(&bytes[8..16])?;
        let size = length(&bytes[16..24])?;
        if header < 28 || bytes[6..8] != [0, 1] || size == 0 || size > limits.table_bytes {
            return Err(BAD_HEADER.into());
        }
        let (input, heap) = bytes
            .get(header..)
            .and_then(|b| b.split_at_checked(packed))
            .ok_or(BAD_HEADER)?;
        let mut xml = Vec::new();
        if !expand_zlib(input, size, &mut xml, inflate) {
            return Err(MALFORMED.into());
        }
        let table = DeltaTable::read(&xml, heap.len(), limits)?;
        Ok(Self { heap, table })
    }

    pub fn entries(&self) -> impl ExactSizeIterator<Item = Entry<'_>> {
        self.table.list(self.heap)
    }
}

impl DeltaTable {
    pub fn read(xml: &[u8], heap: usize, limits: DeltaLimits) -> Result<Self> {
        let limits = limits.bounded();
        let table = Table::parse(xml).ok_or(MALFORMED)?;
        let root = table.root();
        if root.name() != b"xar" {
            return Err(MALFORMED.into());
        }
        let (before, after) = attributes(root)?;
        let mut lists = root.children().filter(|node| node.name() == b"toc");
        let toc = lists.next().ok_or(MALFORMED)?;
        if lists.next().is_some() {
            return Err(MALFORMED.into());
        }
        let mut files = Self {
            heap,
            before,
            after,
            entries: Vec::new(),
            arena: Vec::new(),
        };
        files.read_files(toc, limits)?;

        let mut paths = HashSet::with_capacity(files.entries.len());
        for entry in files.entries() {
            if !paths.insert(entry.path()) {
                return Err(failure("the delta lists ", entry.path(), " twice"));
            }
        }
        Ok(files)
    }

    pub fn entries(&self) -> impl ExactSizeIterator<Item = Entry<'_>> {
        self.list(&[])
    }

    fn list<'a>(&'a self, heap: &'a [u8]) -> impl ExactSizeIterator<Item = Entry<'a>> {
        self.entries.iter().map(move |(kind, metadata)| Entry {
            table: self,
            heap,
            kind: *kind,
            metadata,
        })
    }

    fn read_files(&mut self, toc: Node, limits: DeltaLimits) -> Result<()> {
        let mut path = Vec::new();
        let mut stack = vec![(toc.children(), 0, false)];
        while !stack.is_empty() {
            let depth = stack.len() - 1;
            let (children, parent, under_link) = &mut stack[depth];
            let Some(file) = children.find(|c| c.name() == b"file") else {
                stack.pop();
                continue;
            };
            if depth > limits.path_bytes / 2 {
                return Err("the delta is nested too deeply".into());
            }
            let under_link = *under_link;
            path.truncate(*parent);
            if !path.is_empty() {
                path.push(b'/')
            }
            let (kind, entry) = self.read_file(file, &mut path, limits)?;
            if under_link && !entry.only_removes() {
                return Err("the delta has an entry under a link".into());
            }
            if entry.extracts {
                if kind == Kind::Link {
                    if entry
                        .target
                        .as_ref()
                        .is_none_or(|t| t.is_empty() || t.len() >= limits.path_bytes)
                    {
                        return Err("the delta has a link without a target".into());
                    }
                } else if let Some(mode) = entry.mode
                    && mode != 0o755
                    && (mode != 0o644 || kind == Kind::Folder)
                {
                    return Err(BAD_MODE.into());
                }
            }
            if entry.patches && entry.contents.is_none() {
                return Err("the delta has a patch without data".into());
            }
            if self.entries.len() >= limits.entries {
                return Err("the delta has too many entries".into());
            }
            self.entries.push((kind, entry));
            stack.push((
                file.children(),
                path.len(),
                under_link || kind == Kind::Link,
            ));
        }
        Ok(())
    }

    fn save(&mut self, bytes: &[u8]) -> Range<usize> {
        let start = self.arena.len();
        self.arena.extend_from_slice(bytes);
        start..self.arena.len()
    }

    fn read_file(
        &mut self,
        file: Node,
        path: &mut Vec<u8>,
        limits: DeltaLimits,
    ) -> Result<(Kind, Metadata)> {
        let mut entry = Metadata::default();
        let start = path.len();
        let mut named = false;
        let mut kind = None;
        for child in file.children() {
            match child.name() {
                b"name" => {
                    if named {
                        return Err(BAD_NAME.into());
                    }
                    named = true;
                    match child.attribute() {
                        None => path.extend_from_slice(child.text()),
                        Some(b"base64") => base64(child.text(), path)?,
                        _ => return Err(BAD_NAME.into()),
                    }
                }
                b"type" => {
                    kind = match child.trimmed() {
                        b"file" => Some(Kind::File),
                        b"directory" => Some(Kind::Folder),
                        b"symlink" => Some(Kind::Link),
                        _ => None,
                    }
                }
                b"mode" => {
                    let mode = number(child.trimmed(), 8)
                        .filter(|&v| v <= 0o7777)
                        .ok_or(BAD_MODE)?;
                    entry.mode = Some(mode as u16);
                }
                b"link" => entry.target = Some(self.save(child.text())),
                b"data" => entry.contents = Some(self.read_contents(child, limits)?),
                b"delete" => entry.removes = true,
                b"extract" => entry.extracts = true,
                b"binary-delta" => entry.patches = true,
                b"mod-permissions" => {
                    let mode = number(child.trimmed(), 10)
                        .filter(|v| matches!(v, 0o644 | 0o755))
                        .ok_or("the delta has unsupported permissions")?;
                    entry.permissions = Some(mode as u16);
                }
                b"ea" | b"acl" | b"flags" | b"ext2" | b"FinderInfo" => return Err(BAD_ENTRY.into()),
                _ => (),
            }
        }
        if !limits.is_safe_component(&path[start..]) {
            return Err(BAD_PATH.into());
        }
        let kind = kind.ok_or(BAD_ENTRY)?;
        if path.len() >= limits.path_bytes / 2 {
            return Err(BAD_PATH.into());
        }
        entry.path = self.save(path);
        Ok((kind, entry))
    }

    fn read_contents(&mut self, data: Node, limits: DeltaLimits) -> Result<Contents> {
        let mut length = None;
        let mut offset = None;
        let mut size = None;
        let mut encoding = Encoding::Stored;
        let mut archived = None;
        let mut extracted = None;
        for child in data.children() {
            match child.name() {
                b"length" => length = number(child.trimmed(), 10),
                b"offset" => offset = number(child.trimmed(), 10),
                b"size" => size = number(child.trimmed(), 10),
                b"encoding" => {
                    encoding = match child.attribute() {
                        Some(b"application/x-bzip2") => Encoding::Bzip2,
                        Some(b"application/x-gzip") => Encoding::Zlib,
                        Some(b"application/octet-stream") => Encoding::Stored,
                        _ => return Err("the delta has an unsupported encoding".into()),
                    }
                }
                b"extracted-checksum" => extracted = Some(checksum(child, &mut self.arena)?),
                b"archived-checksum" => archived = Some(checksum(child, &mut self.arena)?),
                _ => (),
            }
        }
        let (Some(length), Some(offset), Some(size), Some(extracted)) =
            (length, offset, size, extracted)
        else {
            return Err(INCOMPLETE.into());
        };
        if offset > self.heap as u64 || length > self.heap as u64 - offset {
            return Err(OUT_OF_BOUNDS.into());
        }
        if size > limits.file_bytes as u64 {
            return Err("the delta has an entry that is too large".into());
        }
        Ok(Contents {
            range: offset as usize..(offset + length) as usize,
            size: size as usize,
            encoding,
            archived,
            extracted,
        })
    }
}
