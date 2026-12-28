use loom_bridge::{LoomBridgeAnswer, border, bytes, find, keep};
use std::sync::Mutex;
use update_delta::{
    BinaryPatch, Bzip2Decoder, Bzip2Error, DeltaArchive, DeltaLimits, Encoding, Kind, Style, expand_bzip2_exact,
    is_valid_table,
};

border! {
    answer telegram_update_delta_check_table = check_table;
    answer telegram_update_delta_open = open_table;
    answer telegram_update_delta_expand_bzip2 = expand_bzip2;
    answer telegram_update_delta_bzip2_open = bzip2_open;
    answer telegram_update_delta_bzip2_step = bzip2_step;
    answer telegram_update_delta_patch = run_patch;
}

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&byte, tail) = rest.split_first()?;
    *rest = tail;
    Some(byte)
}

fn read_u32(rest: &mut &[u8]) -> Option<u32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(u32::from_le_bytes(*head))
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

pub fn check_table(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(vec![u8::from(is_valid_table(input))]))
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

pub fn bzip2_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || Some(Mutex::new(Some(Bzip2Decoder::new_owned(input.to_vec()).ok()?))))
}

fn error_code(err: Bzip2Error) -> u8 {
    match err {
        Bzip2Error::Damaged => 1,
        Bzip2Error::Truncated => 2,
    }
}

pub fn bzip2_step(handle: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let cell = find::<Mutex<Option<Bzip2Decoder<'static>>>>(handle)?;
        let mut guard = cell.lock().ok()?;
        match read_u8(&mut input)? {
            0 => {
                let count = usize::try_from(read_u32(&mut input)?).ok()?;
                if !input.is_empty() || count > (1 << 30) {
                    return None;
                }
                let decoder = guard.as_mut()?;
                let mut out = vec![0u8; 1 + count];
                match decoder.read_exact(&mut out[1..]) {
                    Ok(()) => Some(out),
                    Err(err) => Some(vec![error_code(err)]),
                }
            }
            1 => {
                if !input.is_empty() {
                    return None;
                }
                let decoder = guard.take()?;
                match decoder.finish() {
                    Ok(()) => Some(vec![0]),
                    Err(err) => Some(vec![error_code(err)]),
                }
            }
            _ => None,
        }
    })
}

pub fn run_patch(op: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| match op {
        0 => {
            let max_size = usize::try_from(read_u64(&mut input)?).ok()?;
            let patch = BinaryPatch::new(input, max_size).ok()?;
            Some((patch.new_size() as u64).to_le_bytes().to_vec())
        }
        1 => {
            let max_size = usize::try_from(read_u64(&mut input)?).ok()?;
            let patch_len = usize::try_from(read_u32(&mut input)?).ok()?;
            let (patch_bytes, old_bytes) = input.split_at_checked(patch_len)?;
            let patch = BinaryPatch::new(patch_bytes, max_size).ok()?;
            let mut out = Vec::with_capacity(patch.new_size());
            patch.apply(old_bytes, &mut out).ok()?;
            Some(out)
        }
        _ => None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let kept = loom_bridge::find::<Vec<u8>>(id)?;
        Some((*kept).clone())
    }

    #[test]
    fn validates_tables_and_bzip2_border() {
        assert_eq!(bytes_of(check_table(0, b"<xar/>")), Some(vec![1]));
        assert_eq!(bytes_of(check_table(0, b"<xar>")), Some(vec![0]));
        let hello: Vec<u8> = "425a6839314159265359c1c080e2000001410000100244a00030cd00c3462997177245385090c1c080e2"
            .as_bytes()
            .chunks_exact(2)
            .map(|c| u8::from_str_radix(std::str::from_utf8(c).unwrap(), 16).unwrap())
            .collect();
        assert_eq!(bytes_of(expand_bzip2(6, &hello)), Some(b"hello\n".to_vec()));
        assert!(bytes_of(expand_bzip2(7, &hello)).is_none());
    }
}
