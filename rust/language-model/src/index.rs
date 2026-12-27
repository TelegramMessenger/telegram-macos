pub const BUCKETS: usize = 4096;

pub fn bucket(word: &str) -> usize {
    let hash = word.bytes().fold(0u32, |hash, byte| hash.wrapping_mul(31).wrapping_add(u32::from(byte)));
    hash as usize % BUCKETS
}
