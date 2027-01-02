const MOST_PLACES: usize = 1 << 11;
const BYTES_PER_PLACE: usize = 64;
const SPREAD: u64 = 0x517c_c1b7_2722_0a95;
const SPREAD_ALT: u64 = 0x9e37_79b9_7f4a_7c15;

pub struct Known<'a> {
    names: Vec<(&'a str, Option<u32>)>,
}

impl<'a> Known<'a> {
    pub fn new(bytes: usize) -> Self {
        let places = (bytes / BYTES_PER_PLACE + 1)
            .min(MOST_PLACES)
            .next_power_of_two();
        Self {
            names: vec![("", None); places],
        }
    }

    #[inline(always)]
    pub fn slot(&self, name: &str) -> usize {
        cache_hash(name.as_bytes()) as usize & (self.names.len() - 1)
    }

    #[inline(always)]
    pub fn get_at(&self, slot: usize, name: &str) -> Option<Option<u32>> {
        let (known, id) = self.names[slot];
        (known == name).then_some(id)
    }

    #[inline(always)]
    pub fn set_at(&mut self, slot: usize, name: &'a str, id: Option<u32>) {
        self.names[slot] = (name, id);
    }
}

#[inline(always)]
fn cache_hash(bytes: &[u8]) -> u64 {
    let len = bytes.len();
    let (first, last) = if let (Some(first), Some(last)) =
        (bytes.first_chunk::<8>(), bytes.last_chunk::<8>())
    {
        (u64::from_le_bytes(*first), u64::from_le_bytes(*last))
    } else if let (Some(first), Some(last)) = (bytes.first_chunk::<4>(), bytes.last_chunk::<4>()) {
        (
            u64::from(u32::from_le_bytes(*first)),
            u64::from(u32::from_le_bytes(*last)),
        )
    } else {
        (
            bytes
                .iter()
                .fold(0u64, |all, &byte| (all << 8) | u64::from(byte)),
            0,
        )
    };
    (first ^ last.rotate_left(23) ^ len as u64).wrapping_mul(SPREAD_ALT) >> 32
}

#[inline]
pub fn hash_bytes(bytes: &[u8]) -> u64 {
    let len = bytes.len();
    let hash = if len <= 16 {
        if let (Some(first), Some(last)) = (bytes.first_chunk::<8>(), bytes.last_chunk::<8>()) {
            (u64::from_le_bytes(*first) ^ u64::from_le_bytes(*last).rotate_left(23) ^ len as u64)
                .wrapping_mul(SPREAD)
        } else if let (Some(first), Some(last)) =
            (bytes.first_chunk::<4>(), bytes.last_chunk::<4>())
        {
            (u64::from(u32::from_le_bytes(*first))
                ^ (u64::from(u32::from_le_bytes(*last)) << 32)
                ^ len as u64)
                .wrapping_mul(SPREAD)
        } else {
            let mut value = len as u64;
            for &byte in bytes {
                value = (value << 8) | u64::from(byte);
            }
            value.wrapping_mul(SPREAD)
        }
    } else if len <= 32 {
        let a = u64::from_le_bytes(*bytes.first_chunk::<8>().unwrap());
        let b = u64::from_le_bytes(*bytes[8..].first_chunk::<8>().unwrap());
        let c = u64::from_le_bytes(*bytes[..len - 8].last_chunk::<8>().unwrap());
        let d = u64::from_le_bytes(*bytes.last_chunk::<8>().unwrap());
        let h1 = (a ^ b.rotate_left(21) ^ len as u64).wrapping_mul(SPREAD);
        let h2 = (c ^ d.rotate_left(23)).wrapping_mul(SPREAD_ALT);
        h1 ^ h2
    } else {
        let mut h = (len as u64).wrapping_mul(SPREAD);
        let (chunks, _) = bytes.as_chunks::<8>();
        for chunk in chunks {
            h = (h.rotate_left(5) ^ u64::from_le_bytes(*chunk)).wrapping_mul(SPREAD);
        }
        let last = u64::from_le_bytes(*bytes.last_chunk::<8>().unwrap());
        (h ^ last.rotate_left(23)).wrapping_mul(SPREAD_ALT)
    };
    let h = hash ^ (hash >> 32);
    let h = h.wrapping_mul(SPREAD_ALT);
    h ^ (h >> 32)
}
