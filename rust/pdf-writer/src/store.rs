const SEGMENT: usize = 65_535;
const MOST_SUMS: usize = 5_552;

pub fn stored(bytes: &[u8]) -> Vec<u8> {
    let mut output = Vec::with_capacity(bytes.len() + (bytes.len() / SEGMENT + 1) * 5 + 6);
    output.extend_from_slice(&[0x78, 0x01]);
    let mut rest = bytes;
    loop {
        let (segment, next) = rest.split_at(rest.len().min(SEGMENT));
        output.push(u8::from(next.is_empty()));
        let length = segment.len() as u16;
        output.extend_from_slice(&length.to_le_bytes());
        output.extend_from_slice(&(!length).to_le_bytes());
        output.extend_from_slice(segment);
        rest = next;
        if rest.is_empty() {
            break;
        }
    }
    output.extend_from_slice(&checksum(bytes).to_be_bytes());
    output
}

fn checksum(bytes: &[u8]) -> u32 {
    let (mut low, mut high) = (1u32, 0u32);
    for part in bytes.chunks(MOST_SUMS) {
        let (lanes, tail) = part.as_chunks::<16>();
        let (mut sums, mut totals) = ([0u32; 16], [0u32; 16]);
        for lane in lanes {
            for ((sum, total), &byte) in sums.iter_mut().zip(&mut totals).zip(lane) {
                *sum += u32::from(byte);
                *total += *sum;
            }
        }
        let weighted = totals.iter().sum::<u32>() * 16 - sums.iter().zip(0..).map(|(sum, place)| sum * place).sum::<u32>();
        high += lanes.len() as u32 * 16 * low + weighted;
        low += sums.iter().sum::<u32>();
        for &byte in tail {
            low += u32::from(byte);
            high += low;
        }
        low %= 65_521;
        high %= 65_521;
    }
    high << 16 | low
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_checksum_matches_the_plain_sums() {
        for length in [0, 1, 15, 16, 17, 5551, 5552, 5553, 11_104, 20_000] {
            for byte in [0u8, 1, 255] {
                let bytes: Vec<u8> = (0..length).map(|index| if byte == 1 { (index % 251) as u8 } else { byte }).collect();
                let (mut low, mut high) = (1u32, 0u32);
                for &byte in &bytes {
                    low = (low + u32::from(byte)) % 65_521;
                    high = (high + low) % 65_521;
                }
                assert_eq!(checksum(&bytes), high << 16 | low, "{length} {byte}");
            }
        }
    }

    #[test]
    fn blocks_end_at_the_limit() {
        assert_eq!(stored(b""), [0x78, 1, 1, 0, 0, 255, 255, 0, 0, 0, 1]);
        assert_eq!(stored(b"abc"), [0x78, 1, 1, 3, 0, 252, 255, b'a', b'b', b'c', 2, 0x4D, 1, 0x27]);
        for (count, blocks) in [(SEGMENT, 1), (SEGMENT + 1, 2), (SEGMENT * 2, 2)] {
            let output = stored(&vec![255; count]);
            assert_eq!(output.len(), count + blocks * 5 + 6);
            assert_eq!(output[2], u8::from(blocks == 1));
        }
    }
}
