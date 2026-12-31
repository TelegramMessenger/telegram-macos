#![forbid(unsafe_code)]

mod blake2b;
mod block;
mod memory;

pub use blake2b::blake2b;
use blake2b::digest;
use memory::Memory;

const QUARTETS: [[usize; 4]; 8] = [
    [0, 4, 8, 12],
    [1, 5, 9, 13],
    [2, 6, 10, 14],
    [3, 7, 11, 15],
    [0, 5, 10, 15],
    [1, 6, 11, 12],
    [2, 7, 8, 13],
    [3, 4, 9, 14],
];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Error {
    SaltLength,
    InputLength,
    KeyLength,
    DigestLength,
    Iterations,
    Lanes,
    Memory,
    Allocation,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Parameters {
    pub memory_kib: u32,
    pub iterations: u32,
    pub lanes: u32,
}

impl Parameters {
    pub const STANDARD: Self = Self { memory_kib: 65_536, iterations: 3, lanes: 1 };

    pub fn argon2id(
        self,
        password: &[u8],
        salt: &[u8],
        secret: &[u8],
        associated_data: &[u8],
        output: &mut [u8],
    ) -> Result<(), Error> {
        if salt.len() < 8 {
            return Err(Error::SaltLength);
        }
        let length = u32::try_from(output.len()).map_err(|_| Error::KeyLength)?;
        if length < 4 {
            return Err(Error::KeyLength);
        }
        if self.iterations == 0 {
            return Err(Error::Iterations);
        }
        if !(1..=0xff_ffff).contains(&self.lanes) {
            return Err(Error::Lanes);
        }
        if self.memory_kib / 8 < self.lanes || self.memory_kib > 1 << 20 {
            return Err(Error::Memory);
        }
        let size = |bytes: &[u8]| u32::try_from(bytes.len()).map(u32::to_le_bytes).map_err(|_| Error::InputLength);
        let mut seed = [0; 64];
        digest(
            &[
                &self.lanes.to_le_bytes(),
                &length.to_le_bytes(),
                &self.memory_kib.to_le_bytes(),
                &self.iterations.to_le_bytes(),
                &0x13u32.to_le_bytes(),
                &2u32.to_le_bytes(),
                &size(password)?,
                password,
                &size(salt)?,
                salt,
                &size(secret)?,
                secret,
                &size(associated_data)?,
                associated_data,
            ],
            &mut seed,
        );
        let memory = Memory::new(self, &seed);
        wipe(&mut seed);
        let mut memory = memory?;
        let mut last = [0; 1024];
        memory.fill(&mut last);
        expand(&last, output);
        wipe(&mut last);
        Ok(())
    }
}

fn expand(input: &[u8], mut output: &mut [u8]) {
    let length = (output.len() as u32).to_le_bytes();
    if output.len() <= 64 {
        digest(&[&length, input], output);
        return;
    }
    let mut part = [0; 64];
    digest(&[&length, input], &mut part);
    let mut next = [0; 64];
    loop {
        output[..32].copy_from_slice(&part[..32]);
        output = &mut output[32..];
        if output.len() <= 64 {
            digest(&[&part], output);
            break;
        }
        digest(&[&part], &mut next);
        std::mem::swap(&mut part, &mut next);
    }
    wipe(&mut part);
    wipe(&mut next);
}

pub fn wipe(bytes: &mut [u8]) {
    clear(bytes, 0);
}

#[inline(never)]
fn clear<T: Copy>(values: &mut [T], zero: T) {
    values.fill(zero);
    std::hint::black_box(values);
}
