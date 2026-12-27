use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::fs::{File, OpenOptions};
use std::sync::Mutex;
use telegram_zip_archive::{
    Entry, Error, Limits, Writer, crc32 as zip_crc32, directory as zip_directory,
    payload_range_from_header, store as zip_store,
};

const MAXIMUM_THREADS: usize = 4;

fn read_u16(bytes: &[u8], at: usize) -> Option<u16> {
    let raw = bytes.get(at..at + 2)?;
    Some(u16::from_le_bytes([raw[0], raw[1]]))
}

fn read_u32(bytes: &[u8], at: usize) -> Option<u32> {
    let raw = bytes.get(at..at + 4)?;
    Some(u32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]))
}

fn read_u64(bytes: &[u8], at: usize) -> Option<u64> {
    let raw = bytes.get(at..at + 8)?;
    Some(u64::from_le_bytes([
        raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
    ]))
}

fn error_code(error: Error) -> u8 {
    match error {
        Error::SizeLimit => 1,
        _ => 2,
    }
}

pub fn crc32(seed: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.len() < 4 {
        return false;
    }
    let value = zip_crc32(seed as u32, input);
    out[..4].copy_from_slice(&value.to_le_bytes());
    true
}

pub fn store(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let count = read_u32(input, 0)? as usize;
        let mut entries = Vec::with_capacity(count.min(1024));
        let mut at = 4usize;
        for _ in 0..count {
            let name_len = read_u32(input, at)? as usize;
            at = at.checked_add(4)?;
            let name_end = at.checked_add(name_len)?;
            let name = std::str::from_utf8(input.get(at..name_end)?).ok()?;
            at = name_end;
            let data_len = read_u32(input, at)? as usize;
            at = at.checked_add(4)?;
            let data_end = at.checked_add(data_len)?;
            let data = input.get(at..data_end)?;
            at = data_end;
            entries.push((name, data));
        }
        if at != input.len() {
            return None;
        }
        let limit = usize::try_from(limit).unwrap_or(usize::MAX);
        zip_store(&entries, limit).ok()
    })
}

pub fn directory(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() < 32 {
            return None;
        }
        let limits = Limits {
            archive_bytes: usize::try_from(read_u64(input, 0)?).unwrap_or(usize::MAX),
            entries: usize::try_from(read_u64(input, 8)?).unwrap_or(usize::MAX),
            name_bytes: usize::try_from(read_u64(input, 16)?).unwrap_or(usize::MAX),
            member_bytes: usize::try_from(read_u64(input, 24)?).unwrap_or(usize::MAX),
            allows_deflate: flags & 1 != 0,
            allows_empty: flags & 2 != 0,
        };
        let archive = &input[32..];
        let mut out = Vec::new();
        match zip_directory(archive, &limits, |_| true) {
            Ok(entries) => {
                out.push(0);
                out.extend_from_slice(&(entries.len() as u32).to_le_bytes());
                for entry in entries {
                    out.extend_from_slice(&entry.method.to_le_bytes());
                    out.extend_from_slice(&entry.flags.to_le_bytes());
                    out.extend_from_slice(&entry.compressed_size.to_le_bytes());
                    out.extend_from_slice(&entry.uncompressed_size.to_le_bytes());
                    out.extend_from_slice(&entry.local_header_offset.to_le_bytes());
                    out.extend_from_slice(&(entry.name.len() as u16).to_le_bytes());
                    out.extend_from_slice(entry.name.as_bytes());
                }
            }
            Err(Error::Malformed) => out.push(1),
            Err(Error::Unsupported) => out.push(2),
            Err(Error::SizeLimit) => out.push(3),
            Err(Error::UnexpectedEntry(name)) => {
                out.push(4);
                let len = u16::try_from(name.len()).ok()?;
                out.extend_from_slice(&len.to_le_bytes());
                out.extend_from_slice(name.as_bytes());
            }
            Err(Error::Output) => out.push(1),
        }
        Some(out)
    })
}

pub fn payload_range(total_len: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.len() < 16 || input.len() < 18 {
        return false;
    }
    let Some(method) = read_u16(input, 0) else {
        return false;
    };
    let Some(flags) = read_u16(input, 2) else {
        return false;
    };
    let Some(compressed_size) = read_u32(input, 4) else {
        return false;
    };
    let Some(uncompressed_size) = read_u32(input, 8) else {
        return false;
    };
    let Some(local_header_offset) = read_u32(input, 12) else {
        return false;
    };
    let Some(name_len) = read_u16(input, 16) else {
        return false;
    };
    let Some(name_end) = 18usize.checked_add(usize::from(name_len)) else {
        return false;
    };
    let Some(name_bytes) = input.get(18..name_end) else {
        return false;
    };
    let Ok(name) = std::str::from_utf8(name_bytes) else {
        return false;
    };
    let header = &input[name_end..];
    let entry = Entry {
        name,
        method,
        flags,
        compressed_size,
        uncompressed_size,
        local_header_offset,
    };
    let Ok(total) = usize::try_from(total_len) else {
        return false;
    };
    let Ok(range) = payload_range_from_header(&entry, total, header) else {
        return false;
    };
    out[0..8].copy_from_slice(&(range.start as u64).to_le_bytes());
    out[8..16].copy_from_slice(&(range.end as u64).to_le_bytes());
    true
}

pub fn writer_create(threads: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &Mutex<Option<Writer<File>>>| 0,
        || {
            let path = std::str::from_utf8(input).ok()?;
            if path.is_empty() {
                return None;
            }
            let file = OpenOptions::new()
                .write(true)
                .create(true)
                .truncate(true)
                .open(path)
                .ok()?;
            let workers = usize::try_from(threads)
                .unwrap_or(1)
                .clamp(1, MAXIMUM_THREADS);
            Some(Mutex::new(Some(Writer::new(file, workers))))
        },
    )
}

pub fn writer_begin(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() || input.len() < 4 {
        return false;
    }
    let Some(modified) = read_u32(input, 0) else {
        return false;
    };
    let Ok(name) = std::str::from_utf8(&input[4..]) else {
        out[0] = 2;
        return true;
    };
    let Some(kept) = find::<Mutex<Option<Writer<File>>>>(id) else {
        out[0] = 2;
        return true;
    };
    let Ok(mut guard) = kept.lock() else {
        out[0] = 2;
        return true;
    };
    let Some(writer) = guard.as_mut() else {
        out[0] = 2;
        return true;
    };
    out[0] = match writer.begin(name, modified) {
        Ok(()) => 0,
        Err(error) => error_code(error),
    };
    true
}

pub fn writer_write(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Some(kept) = find::<Mutex<Option<Writer<File>>>>(id) else {
        out[0] = 2;
        return true;
    };
    let Ok(mut guard) = kept.lock() else {
        out[0] = 2;
        return true;
    };
    let Some(writer) = guard.as_mut() else {
        out[0] = 2;
        return true;
    };
    out[0] = match writer.write(input) {
        Ok(()) => 0,
        Err(error) => error_code(error),
    };
    true
}

pub fn writer_finish(id: u64, _: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Some(kept) = find::<Mutex<Option<Writer<File>>>>(id) else {
        out[0] = 2;
        return true;
    };
    let Ok(mut guard) = kept.lock() else {
        out[0] = 2;
        return true;
    };
    let Some(writer) = guard.take() else {
        out[0] = 0;
        return true;
    };
    out[0] = match writer.finish() {
        Ok(_) => 0,
        Err(error) => error_code(error),
    };
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crc_and_invalid_inputs_are_checked() {
        let mut out = [0u8; 4];
        assert!(crc32(0, b"123456789", &mut out));
        assert_eq!(u32::from_le_bytes(out), 0xcbf4_3926);
        assert!(!crc32(0, b"123", &mut [0; 2]));
        assert!(!payload_range(0, &[0; 4], &mut [0; 16]));
        assert!(!writer_begin(0, &[0; 2], &mut [0; 1]));
    }
}
