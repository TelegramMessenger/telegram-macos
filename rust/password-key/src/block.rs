use crate::{QUARTETS, clear};

#[derive(Clone, Copy)]
pub(crate) struct Block(pub [u64; 128]);

impl Block {
    pub const ZERO: Self = Self([0; 128]);

    pub fn load(&mut self, bytes: &[u8; 1024]) {
        for (word, chunk) in self.0.iter_mut().zip(bytes.as_chunks::<8>().0) {
            *word = u64::from_le_bytes(*chunk);
        }
    }

    pub fn store(&self, bytes: &mut [u8; 1024]) {
        for (word, chunk) in self.0.iter().zip(bytes.as_chunks_mut::<8>().0) {
            *chunk = word.to_le_bytes();
        }
    }

    pub fn xor(&mut self, other: &Self) {
        for (word, rhs) in self.0.iter_mut().zip(&other.0) {
            *word ^= rhs;
        }
    }

    pub fn mix(&mut self, other: &Self) {
        self.xor(other);
        let mut work = *self;
        let rows = work.0.as_chunks_mut::<16>().0;
        for row in rows.iter_mut() {
            permute(row);
        }
        let mut column = [0; 16];
        for pair in (0..16).step_by(2) {
            for (row, chunk) in rows.iter().zip(column.as_chunks_mut::<2>().0) {
                chunk.copy_from_slice(&row[pair..pair + 2]);
            }
            permute(&mut column);
            for (row, chunk) in rows.iter_mut().zip(column.as_chunks::<2>().0) {
                row[pair..pair + 2].copy_from_slice(chunk);
            }
        }
        self.xor(&work);
        clear(&mut column, 0);
        clear(&mut work.0, 0);
    }
}

#[inline(always)]
fn permute(row: &mut [u64; 16]) {
    quarter(row, QUARTETS[0]);
    quarter(row, QUARTETS[1]);
    quarter(row, QUARTETS[2]);
    quarter(row, QUARTETS[3]);
    quarter(row, QUARTETS[4]);
    quarter(row, QUARTETS[5]);
    quarter(row, QUARTETS[6]);
    quarter(row, QUARTETS[7]);
}

#[inline(always)]
fn quarter(row: &mut [u64; 16], [a, b, c, d]: [usize; 4]) {
    row[a] = sum(row[a], row[b]);
    row[d] = (row[d] ^ row[a]).rotate_right(32);
    row[c] = sum(row[c], row[d]);
    row[b] = (row[b] ^ row[c]).rotate_right(24);
    row[a] = sum(row[a], row[b]);
    row[d] = (row[d] ^ row[a]).rotate_right(16);
    row[c] = sum(row[c], row[d]);
    row[b] = (row[b] ^ row[c]).rotate_right(63);
}

fn sum(x: u64, y: u64) -> u64 {
    let product = u64::from(x as u32) * u64::from(y as u32);
    x.wrapping_add(y).wrapping_add(product.wrapping_mul(2))
}
