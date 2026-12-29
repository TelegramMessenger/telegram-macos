use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::io::{self, Write};
use std::sync::Mutex;
use std::sync::mpsc::{Receiver, SyncSender, sync_channel};
use std::thread;
use update_delta::{
    BinaryPatch, DeltaArchive, DeltaLimits, Encoding, Kind, Style, expand_bzip2_exact,
};

border! {
    answer telegram_update_delta_open = open_table;
    answer telegram_update_delta_expand_bzip2 = expand_bzip2;
    answer telegram_update_delta_patch_open = open_patch;
    answer telegram_update_delta_patch_start = start_patch;
    answer telegram_update_delta_patch_part = next_part;
}

fn read_u64(rest: &mut &[u8]) -> Option<u64> {
    let (head, tail) = rest.split_first_chunk::<8>()?;
    *rest = tail;
    Some(u64::from_le_bytes(*head))
}

fn push_bytes(out: &mut Vec<u8>, data: &[u8]) -> Option<()> {
    out.extend_from_slice(&u32::try_from(data.len()).ok()?.to_le_bytes());
    out.extend_from_slice(data);
    Some(())
}

fn push_style(style: Style) -> u8 {
    match style {
        Style::Sha1 => 1,
        Style::Sha256 => 2,
        Style::Sha512 => 3,
    }
}

pub fn open_table(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let limits = DeltaLimits {
            entries: usize::try_from(read_u64(&mut input)?).ok()?,
            table_bytes: usize::try_from(read_u64(&mut input)?).ok()?,
            file_bytes: usize::try_from(read_u64(&mut input)?).ok()?,
            path_bytes: usize::try_from(read_u64(&mut input)?).ok()?,
            name_bytes: usize::try_from(read_u64(&mut input)?).ok()?,
        };
        let heap_start = read_u64(&mut input)?;
        let heap_len = usize::try_from(read_u64(&mut input)?).ok()?;
        match DeltaArchive::open_table(input, heap_len, limits) {
            Err(failure) => {
                let mut out = Vec::with_capacity(1 + failure.0.len());
                out.push(1);
                out.extend_from_slice(&failure.0);
                Some(out)
            }
            Ok(archive) => {
                let mut out = Vec::with_capacity(85 + archive.entries().len() * 64);
                out.push(0);
                out.extend_from_slice(&archive.before);
                out.extend_from_slice(&archive.after);
                out.extend_from_slice(&u32::try_from(archive.entries().len()).ok()?.to_le_bytes());
                for entry in archive.entries() {
                    push_bytes(&mut out, entry.path())?;
                    out.push(match entry.kind {
                        Kind::File => 0,
                        Kind::Folder => 1,
                        Kind::Link => 2,
                    });
                    match entry.mode() {
                        Some(mode) => {
                            out.push(1);
                            out.extend_from_slice(&mode.to_le_bytes());
                        }
                        None => out.push(0),
                    }
                    match entry.target() {
                        Some(target) => {
                            out.push(1);
                            push_bytes(&mut out, target)?;
                        }
                        None => out.push(0),
                    }
                    let range = entry.raw_range();
                    let flags = u8::from(entry.removes())
                        | (u8::from(entry.extracts()) << 1)
                        | (u8::from(entry.patches()) << 2)
                        | (u8::from(entry.permissions().is_some()) << 3)
                        | (u8::from(range.is_some()) << 4);
                    out.push(flags);
                    if let Some(permissions) = entry.permissions() {
                        out.extend_from_slice(&permissions.to_le_bytes());
                    }
                    if let Some(range) = range {
                        let start = heap_start.checked_add(range.start as u64)?;
                        let end = heap_start.checked_add(range.end as u64)?;
                        out.extend_from_slice(&start.to_le_bytes());
                        out.extend_from_slice(&end.to_le_bytes());
                        out.extend_from_slice(&(entry.size()? as u64).to_le_bytes());
                        out.push(match entry.encoding()? {
                            Encoding::Stored => 0,
                            Encoding::Bzip2 => 1,
                            Encoding::Zlib => 2,
                        });
                        match entry.archived_checksum() {
                            Some((style, digest)) => {
                                out.push(push_style(style));
                                out.push(u8::try_from(digest.len()).ok()?);
                                out.extend_from_slice(digest);
                            }
                            None => out.push(0),
                        }
                        let (style, digest) = entry.extracted_checksum()?;
                        out.push(push_style(style));
                        out.push(u8::try_from(digest.len()).ok()?);
                        out.extend_from_slice(digest);
                    }
                }
                Some(out)
            }
        }
    })
}

pub fn expand_bzip2(size: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let size = usize::try_from(size).ok()?;
        expand_bzip2_exact(input, size)
    })
}

struct Patch {
    bytes: Vec<u8>,
    size: usize,
}

type Parts = Mutex<Receiver<Vec<u8>>>;

struct Queue(SyncSender<Vec<u8>>);

impl Write for Queue {
    fn write(&mut self, part: &[u8]) -> io::Result<usize> {
        self.0
            .send(part.to_vec())
            .map_err(|_| io::ErrorKind::BrokenPipe)?;
        Ok(part.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

pub fn open_patch(maximum: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |patch: &Patch| patch.size,
        || {
            let maximum = usize::try_from(maximum).ok()?;
            Some(Patch {
                size: BinaryPatch::new(input, maximum).ok()?.new_size(),
                bytes: input.to_vec(),
            })
        },
    )
}

pub fn start_patch(id: u64, old: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &Parts| 0,
        || {
            let patch = find::<Patch>(id)?;
            let old = old.to_vec();
            let (queue, parts) = sync_channel(1);
            thread::Builder::new()
                .spawn(move || {
                    BinaryPatch::new(&patch.bytes, patch.size)?.apply(&old, Queue(queue))
                })
                .ok()?;
            Some(Mutex::new(parts))
        },
    )
}

pub fn next_part(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| find::<Parts>(id)?.lock().ok()?.recv().ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id_of(answer: LoomBridgeAnswer) -> Option<u64> {
        (answer.state == 0).then_some(answer.id)
    }

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        find::<Vec<u8>>(id_of(answer)?).map(|kept| kept.to_vec())
    }

    #[test]
    fn expands_bzip2_to_the_exact_size() {
        let hello: Vec<u8> = "425a6839314159265359c1c080e2000001410000100244a00030cd00c3462997177245385090c1c080e2"
            .as_bytes()
            .chunks_exact(2)
            .map(|c| u8::from_str_radix(std::str::from_utf8(c).unwrap(), 16).unwrap())
            .collect();
        assert_eq!(bytes_of(expand_bzip2(6, &hello)), Some(b"hello\n".to_vec()));
        assert!(bytes_of(expand_bzip2(7, &hello)).is_none());
    }

    #[test]
    fn a_patched_file_comes_in_parts() {
        const SIZE: usize = (2 << 20) + 5;
        let old: Vec<u8> = (0..SIZE).map(|i| (i % 251) as u8).collect();
        let patch = |difference: usize| {
            let numbers = [24, difference, SIZE, SIZE, 0, 0].map(|n| (n as u64).to_le_bytes());
            [b"BSDIFN40", numbers.as_flattened(), &vec![1; difference]].concat()
        };
        let parts = |difference| {
            let patch = id_of(open_patch(SIZE as u64, &patch(difference))).unwrap();
            let parts = id_of(start_patch(patch, &old)).unwrap();
            std::iter::from_fn(move || bytes_of(next_part(parts, &[]))).collect::<Vec<_>>()
        };
        let whole = parts(SIZE);
        let new: Vec<u8> = old.iter().map(|byte| byte + 1).collect();
        let sizes: Vec<usize> = whole.iter().map(Vec::len).collect();
        assert_eq!(sizes, [1 << 20, 1 << 20, 5]);
        assert_eq!(whole.concat(), new);
        assert_eq!(parts(SIZE - 1).concat(), new[..2 << 20]);
        assert!(id_of(open_patch(SIZE as u64 - 1, &patch(SIZE))).is_none());
        assert!(id_of(start_patch(u64::MAX, &old)).is_none());
        assert!(bytes_of(next_part(u64::MAX, &[])).is_none());
    }
}
