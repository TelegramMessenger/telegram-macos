const LANES: usize = 16;

static TABLES: [[u32; 256]; LANES] = tables();

const fn tables() -> [[u32; 256]; LANES] {
    let mut tables = [[0; 256]; LANES];
    let mut lane = 0;
    while lane < LANES {
        let mut index = 0;
        while index < 256 {
            let mut value = if lane == 0 { (index as u32) << 24 } else { tables[lane - 1][index] };
            let mut bit = 0;
            while bit < 8 {
                value = if value & 0x8000_0000 == 0 { value << 1 } else { value << 1 ^ 0x04c1_1db7 };
                bit += 1;
            }
            tables[lane][index] = value;
            index += 1;
        }
        lane += 1;
    }
    tables
}

pub fn checksum(start: u32, bytes: &[u8]) -> u32 {
    let (blocks, rest) = bytes.as_chunks::<LANES>();
    let value = blocks.iter().fold(start, |value, block| {
        let mut block = *block;
        for (byte, old) in block.iter_mut().zip(value.to_be_bytes()) {
            *byte ^= old;
        }
        block.iter().zip(TABLES.iter().rev()).fold(0, |sum, (byte, table)| sum ^ table[usize::from(*byte)])
    });
    rest.iter().fold(value, |value, byte| value << 8 ^ TABLES[0][usize::from((value >> 24) as u8 ^ byte)])
}
