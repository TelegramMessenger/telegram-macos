use crate::clear;

#[derive(Clone, Copy)]
#[repr(C, align(16))]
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
        let mut work = Self::ZERO;
        self.xor(other);
        work.0.copy_from_slice(&self.0);
        permute_block(&mut work.0);
        self.xor(&work);
        clear(&mut work.0, 0);
    }

    pub fn fill_from(&mut self, previous: &Self, other: &Self, work: &mut Self, xor_existing: bool) {
        if xor_existing {
            for (((slot, dst), &prev), &rhs) in
                work.0.iter_mut().zip(&mut self.0).zip(&previous.0).zip(&other.0)
            {
                let x = prev ^ rhs;
                *slot = x;
                *dst ^= x;
            }
        } else {
            for (((slot, dst), &prev), &rhs) in
                work.0.iter_mut().zip(&mut self.0).zip(&previous.0).zip(&other.0)
            {
                let x = prev ^ rhs;
                *slot = x;
                *dst = x;
            }
        }
        permute_block(&mut work.0);
        self.xor(work);
    }
}

#[inline(always)]
fn permute_block(data: &mut [u64; 128]) {
    for row in data.as_chunks_mut::<16>().0.iter_mut() {
        permute_row(row);
    }
    let mut col = [0u64; 16];
    for p in (0..16).step_by(2) {
        col = [
            data[p],
            data[p + 1],
            data[16 + p],
            data[16 + p + 1],
            data[32 + p],
            data[32 + p + 1],
            data[48 + p],
            data[48 + p + 1],
            data[64 + p],
            data[64 + p + 1],
            data[80 + p],
            data[80 + p + 1],
            data[96 + p],
            data[96 + p + 1],
            data[112 + p],
            data[112 + p + 1],
        ];
        permute_row(&mut col);
        for r in 0..8 {
            data[r * 16 + p] = col[r * 2];
            data[r * 16 + p + 1] = col[r * 2 + 1];
        }
    }
    clear(&mut col, 0);
}

#[inline(always)]
fn permute_row(r: &mut [u64; 16]) {
    let mut a = [r[0], r[1], r[2], r[3]];
    let mut b = [r[4], r[5], r[6], r[7]];
    let mut c = [r[8], r[9], r[10], r[11]];
    let mut d = [r[12], r[13], r[14], r[15]];
    quarter_row(&mut a, &mut b, &mut c, &mut d);
    let mut b2 = [b[1], b[2], b[3], b[0]];
    let mut c2 = [c[2], c[3], c[0], c[1]];
    let mut d2 = [d[3], d[0], d[1], d[2]];
    quarter_row(&mut a, &mut b2, &mut c2, &mut d2);
    r[0..4].copy_from_slice(&a);
    r[4..8].copy_from_slice(&[b2[3], b2[0], b2[1], b2[2]]);
    r[8..12].copy_from_slice(&[c2[2], c2[3], c2[0], c2[1]]);
    r[12..16].copy_from_slice(&[d2[1], d2[2], d2[3], d2[0]]);
}

#[inline(always)]
fn quarter_row(a: &mut [u64; 4], b: &mut [u64; 4], c: &mut [u64; 4], d: &mut [u64; 4]) {
    add_mul(a, b);
    for i in 0..4 {
        d[i] = (d[i] ^ a[i]).rotate_right(32);
    }
    add_mul(c, d);
    for i in 0..4 {
        b[i] = (b[i] ^ c[i]).rotate_right(24);
    }
    add_mul(a, b);
    for i in 0..4 {
        d[i] = (d[i] ^ a[i]).rotate_right(16);
    }
    add_mul(c, d);
    for i in 0..4 {
        b[i] = (b[i] ^ c[i]).rotate_right(63);
    }
}

#[inline(always)]
fn add_mul(a: &mut [u64; 4], b: &[u64; 4]) {
    let mut products = [0u64; 4];
    for i in 0..4 {
        products[i] = u64::from(a[i] as u32) * u64::from(b[i] as u32);
    }
    for i in 0..4 {
        a[i] = a[i].wrapping_add(b[i]).wrapping_add(products[i] << 1);
    }
}
