#![forbid(unsafe_code)]

mod baseline;
mod parts;
pub mod photo;
mod scan;
mod stream;
mod tables;
mod transform;

pub use baseline::{encode, encode_on};
pub use stream::Writer;

pub fn huffman_table(counts: &[u64], id: u8) -> Vec<u8> {
    scan::huffman(counts, id)
}

pub fn empty_scan(blocks: usize, is_refinement: bool, first: usize, last: usize, shift: usize, id: u8) -> Option<(Vec<u8>, Vec<u8>)> {
    if blocks > 1_000_000 || first < 1 || last > 63 || first > last || shift > 2 {
        return None;
    }
    let empty = transform::Block { dc: 0, levels: [0; 64], present: [0; 3] };
    let mut scan = scan::Scan::new();
    for _ in 0..blocks {
        if is_refinement {
            scan.refine(&empty, shift);
        } else {
            scan.first(&empty, first, last, shift);
        }
    }
    let mut file = Vec::new();
    scan.write(&mut file, &[], id);
    if file.len() < 8 {
        return None;
    }
    let table_length = usize::from(u16::from_be_bytes([file[2], file[3]]));
    let header_end = 2usize.checked_add(table_length)?;
    let body_start = header_end.checked_add(4)?;
    if table_length < 2 || body_start > file.len() {
        return None;
    }
    Some((file[4..header_end].to_vec(), file[body_start..].to_vec()))
}

#[cfg(test)]
mod tests;
