static TABLES: [[u32; 256]; 16] = tables();

pub fn crc32(before: u32, bytes: &[u8]) -> u32 {
    let (blocks, rest) = bytes.as_chunks::<16>();
    let mut checksum = !before;
    for block in blocks {
        let first = checksum.to_le_bytes();
        checksum = 0;
        for (index, byte) in block.iter().enumerate() {
            let byte = byte ^ first.get(index).unwrap_or(&0);
            checksum ^= TABLES[15 - index][usize::from(byte)];
        }
    }
    for byte in rest {
        checksum = checksum >> 8 ^ TABLES[0][usize::from(checksum as u8 ^ byte)];
    }
    !checksum
}

const fn tables() -> [[u32; 256]; 16] {
    let mut tables = [[0; 256]; 16];
    let mut index = 0;
    while index < 16 * 256 {
        let mut value = match index / 256 {
            0 => index as u32,
            table => tables[table - 1][index % 256],
        };
        let mut bit = 0;
        while bit < 8 {
            value = value >> 1 ^ 0xEDB8_8320 * (value & 1);
            bit += 1;
        }
        tables[index / 256][index % 256] = value;
        index += 1;
    }
    tables
}
