use crate::tables::{CHROMA, LUMA, ZIGZAG};

pub fn quantization(percent: u32) -> [[u8; 64]; 2] {
    let factor = if percent < 50 { 5000 / percent } else { 200 - 2 * percent };
    [LUMA, CHROMA].map(|table| table.map(|v| ((u32::from(v) * factor + 50) / 100).clamp(1, 255) as u8))
}

pub fn ordered(table: &[u8; 64]) -> [u8; 64] {
    ZIGZAG.map(|i| table[i])
}

pub fn header() -> Vec<u8> {
    let mut file = vec![0xff, 0xd8];
    segment(&mut file, 0xe0, b"JFIF\0\x01\x01\0\0\x01\0\x01\0\0");
    file
}

pub fn segment(file: &mut Vec<u8>, marker: u8, data: &[u8]) {
    file.extend_from_slice(&[255, marker]);
    file.extend_from_slice(&((data.len() + 2) as u16).to_be_bytes());
    file.extend_from_slice(data);
}

pub fn frame(file: &mut Vec<u8>, width: usize, height: usize, progressive: bool) {
    let [w0, w1] = (width as u16).to_be_bytes();
    let [h0, h1] = (height as u16).to_be_bytes();
    let (marker, sampling) = if progressive { (0xc2, 0x22) } else { (0xc0, 0x11) };
    segment(file, marker, &[8, h0, h1, w0, w1, 3, 1, sampling, 0, 2, 0x11, 1, 3, 0x11, 1]);
}

pub fn codes(definition: &[u8]) -> [u32; 256] {
    let mut codes = [0; 256];
    let mut index = 17;
    let mut code = 0;
    for (i, &count) in definition[1..17].iter().enumerate() {
        for _ in 0..count {
            codes[definition[index] as usize] = code << 8 | (i + 1) as u32;
            index += 1;
            code += 1;
        }
        code <<= 1;
    }
    codes
}

#[derive(Default)]
pub struct Writer {
    bits: u64,
    count: u32,
    unstuffed: bool,
}

impl Writer {
    pub fn unstuffed() -> Self {
        Self { unstuffed: true, ..Self::default() }
    }

    pub fn join(&mut self, file: &mut Vec<u8>, bytes: &[u8], rest: &Self) {
        for &word in bytes.as_chunks::<4>().0 {
            self.put(file, 0, u32::from_be_bytes(word), 32);
        }
        self.put(file, 0, (rest.bits & ((1 << rest.count) - 1)) as u32, rest.count);
    }

    #[inline]
    pub fn put(&mut self, file: &mut Vec<u8>, code: u32, value: u32, len: u32) {
        let size = (code & 255) + len;
        self.bits = (self.bits << size) | (u64::from(code >> 8) << len) | u64::from(value);
        self.count += size;
        if self.count >= 32 {
            self.count -= 32;
            let word = (self.bits >> self.count) as u32;
            if self.unstuffed || (!word).wrapping_sub(0x0101_0101) & word & 0x8080_8080 == 0 {
                file.extend_from_slice(&word.to_be_bytes());
            } else {
                for byte in word.to_be_bytes() {
                    Self::append(file, byte)
                }
            }
        }
    }

    fn append(file: &mut Vec<u8>, byte: u8) {
        file.push(byte);
        if byte == 255 {
            file.push(0)
        }
    }

    pub fn finish(mut self, file: &mut Vec<u8>) {
        let padding = self.count.wrapping_neg() % 8;
        self.put(file, 0, (1 << padding) - 1, padding);
        while self.count > 0 {
            self.count -= 8;
            Self::append(file, (self.bits >> self.count) as u8);
        }
    }
}
