use crate::{DIRECTORY_HEADER, END_OF_DIRECTORY, Error, LOCAL_HEADER, crc32, put};

const TIME_AND_DATE: u32 = 33 << 16;
const REGULAR_FILE: u32 = 0o100644 << 16;

pub fn store(entries: &[(&str, &[u8])], limit: usize) -> Result<Vec<u8>, Error> {
    let limit = limit.min(u32::MAX as usize);
    let mut size = 22usize;
    let mut directory_size = 0;
    if entries.len() > usize::from(u16::MAX) || limit < size {
        return Err(Error::SizeLimit);
    }
    for (name, bytes) in entries {
        let headers = 76 + name.len() * 2;
        if name.len() > usize::from(u16::MAX)
            || headers
                .checked_add(bytes.len())
                .is_none_or(|added| added > limit - size)
        {
            return Err(Error::SizeLimit);
        }
        size += headers + bytes.len();
        directory_size += 46 + name.len();
    }
    let mut archive = Vec::with_capacity(size);
    let mut directory = Vec::with_capacity(directory_size);
    for (name, bytes) in entries {
        let offset = archive.len() as u32;
        let mut header = [0; 26];
        header[0] = 20;
        header[3] = 0x08;
        header[6..10].copy_from_slice(&TIME_AND_DATE.to_le_bytes());
        header[10..14].copy_from_slice(&crc32(0, bytes).to_le_bytes());
        header[14..18].copy_from_slice(&(bytes.len() as u32).to_le_bytes());
        header[18..22].copy_from_slice(&(bytes.len() as u32).to_le_bytes());
        header[22..24].copy_from_slice(&(name.len() as u16).to_le_bytes());
        put(&mut archive, LOCAL_HEADER.to_le_bytes());
        put(&mut archive, header);
        archive.extend_from_slice(name.as_bytes());
        archive.extend_from_slice(bytes);
        put(&mut directory, DIRECTORY_HEADER.to_le_bytes());
        put(&mut directory, 0x0314u16.to_le_bytes());
        put(&mut directory, header);
        put(&mut directory, [0; 6]);
        put(&mut directory, REGULAR_FILE.to_le_bytes());
        put(&mut directory, offset.to_le_bytes());
        directory.extend_from_slice(name.as_bytes());
    }
    let offset = archive.len() as u32;
    archive.extend_from_slice(&directory);
    put(&mut archive, END_OF_DIRECTORY.to_le_bytes());
    put(&mut archive, [0; 4]);
    put(&mut archive, (entries.len() as u16).to_le_bytes());
    put(&mut archive, (entries.len() as u16).to_le_bytes());
    put(&mut archive, (directory.len() as u32).to_le_bytes());
    put(&mut archive, offset.to_le_bytes());
    put(&mut archive, [0; 2]);
    Ok(archive)
}
