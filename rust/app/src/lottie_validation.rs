use telegram_lottie_request::valid_open_lengths;

fn validates(layout: u64, header: &[u8], output: &mut [u8]) -> bool {
    if header.len() != 4 || !output.is_empty() { return false; }
    let options = (layout & 0xffff_ffff) as usize;
    let input = u32::from_be_bytes(header.try_into().unwrap()) as usize;
    valid_open_lengths(options, input) && layout >> 32 == 8 + options as u64 + input as u64
}
loom_bridge::border! { fill telegram_lottie_open_validate = validates; }

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_lottie_request::{MAXIMUM_JSON_SIZE, MAXIMUM_OPTIONS_SIZE};

    #[test]
    fn open_headers_match_wire_boundaries() {
        for options in [0, 1, MAXIMUM_OPTIONS_SIZE, MAXIMUM_OPTIONS_SIZE + 1, u32::MAX as usize] {
            for input in [0, 1, MAXIMUM_JSON_SIZE, MAXIMUM_JSON_SIZE + 1, u32::MAX as usize] {
                let size = 8 + options as u64 + input as u64;
                if size > u32::MAX as u64 { continue; }
                let header = (input as u32).to_be_bytes();
                let layout = size << 32 | options as u64;
                let expected = options <= MAXIMUM_OPTIONS_SIZE && (1..=MAXIMUM_JSON_SIZE).contains(&input);
                assert_eq!(validates(layout, &header, &mut []), expected);
                assert!(!validates((size - 1) << 32 | options as u64, &header, &mut []));
                assert!(!validates(layout, &header[..3], &mut []));
                assert!(!validates(layout, &header, &mut [0]));
            }
        }
    }
}
