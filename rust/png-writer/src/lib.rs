#![forbid(unsafe_code)]

mod deflate;
mod filter;
mod huffman;

pub use deflate::compress;
use telegram_zip_archive::crc32;

pub fn code_lengths(frequencies: &[u32], limit: usize) -> Option<Vec<u8>> {
    let mut counts = [0; 286];
    counts.get_mut(..frequencies.len())?.copy_from_slice(frequencies);
    let symbols = frequencies.iter().filter(|&&n| n > 0).count();
    if !(1..=15).contains(&limit) || !(2..=1 << limit).contains(&symbols) {
        return None;
    }
    frequencies.iter().copied().try_fold(0u32, u32::checked_add)?;
    Some(huffman::lengths(&counts, limit)[..frequencies.len()].to_vec())
}

pub fn encode(width: i64, height: i64, premultiplied_rgba: &[u8], compressed: bool) -> Option<Vec<u8>> {
    let workers = if compressed && premultiplied_rgba.len() >= 1 << 20 {
        std::thread::available_parallelism().map_or(1, usize::from)
    } else {
        1
    };
    encode_with_workers(width, height, premultiplied_rgba, compressed, workers)
}

pub fn encode_with_workers(
    width: i64,
    height: i64,
    premultiplied_rgba: &[u8],
    compressed: bool,
    workers: usize,
) -> Option<Vec<u8>> {
    if width <= 0
        || height <= 0
        || width > (16 << 20) / height
        || premultiplied_rgba.len() != (width * height * 4) as usize
    {
        return None;
    }
    let stride = width as usize * 4;
    let count = (stride + 1) * height as usize;
    let capacity = if compressed { count.min(256 * 1024) } else { count + 5 * count.div_ceil(65535) + 63 };
    let mut file = Vec::with_capacity(capacity);
    file.extend_from_slice(b"\x89PNG\r\n\x1a\n");
    file.extend_from_slice(b"\0\0\0\rIHDR");
    file.extend_from_slice(&(width as u32).to_be_bytes());
    file.extend_from_slice(&(height as u32).to_be_bytes());
    file.extend_from_slice(&[8, 6, 0, 0, 0]);
    let crc = crc32(0, &file[12..]);
    file.extend_from_slice(&crc.to_be_bytes());
    file.extend_from_slice(b"\0\0\0\0IDAT");
    deflate::write(&mut file, premultiplied_rgba, stride, compressed, workers);
    let size = (file.len() - 41) as u32;
    file[33..37].copy_from_slice(&size.to_be_bytes());
    let crc = crc32(0, &file[37..]);
    file.extend_from_slice(&crc.to_be_bytes());
    file.extend_from_slice(b"\0\0\0\0IEND\xaeB\x60\x82");
    Some(file)
}
