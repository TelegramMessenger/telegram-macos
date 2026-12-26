const LANES: usize = 4;

static TABLES: [[u32; 256]; 8 * LANES] = tables();

pub fn crc32(before: u32, bytes: &[u8]) -> u32 {
    let (words, rest) = bytes.as_chunks::<8>();
    let (groups, _) = words.as_chunks::<LANES>();
    let groups = &groups[..groups.len().saturating_sub(1)];
    let mut lanes = [!before, 0, 0, 0];
    for group in groups {
        for (lane, word) in lanes.iter_mut().zip(group) {
            *lane = step(*lane, *word, 8 * LANES - 1);
        }
    }
    let mut lanes = lanes.into_iter();
    let mut checksum = 0;
    for word in &words[groups.len() * LANES..] {
        checksum = step(checksum ^ lanes.next().unwrap_or(0), *word, 7);
    }
    checksum ^= lanes.next().unwrap_or(0);
    for byte in rest {
        checksum = checksum >> 8 ^ TABLES[0][usize::from(checksum as u8 ^ byte)];
    }
    !checksum
}

fn step(before: u32, word: [u8; 8], farthest: usize) -> u32 {
    let mixed = u64::from_le_bytes(word) ^ u64::from(before);
    mixed
        .to_le_bytes()
        .iter()
        .enumerate()
        .fold(0, |checksum, (place, byte)| {
            checksum ^ TABLES[farthest - place][usize::from(*byte)]
        })
}

const fn tables() -> [[u32; 256]; 8 * LANES] {
    let mut tables = [[0; 256]; 8 * LANES];
    let mut index = 0;
    while index < 256 * 8 * LANES {
        let mut value = match index / 256 {
            0 => index as u32,
            table => tables[table - 1][index % 256],
        };
        let mut bit = 0;
        while bit < 8 {
            value = (value >> 1) ^ (0xEDB8_8320 * (value & 1));
            bit += 1;
        }
        tables[index / 256][index % 256] = value;
        index += 1;
    }
    tables
}
