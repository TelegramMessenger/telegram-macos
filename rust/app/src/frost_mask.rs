use telegram_frost_mask::{eroded, mask};

fn read_u32(bytes: &[u8]) -> Option<(usize, &[u8])> {
    let (head, rest) = bytes.split_first_chunk::<4>()?;
    Some((u32::from_le_bytes(*head) as usize, rest))
}

fn read_f64(bytes: &[u8]) -> Option<(f64, &[u8])> {
    let (head, rest) = bytes.split_first_chunk::<8>()?;
    Some((f64::from_le_bytes(*head), rest))
}

fn frost_mask(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((width, rest)) = read_u32(input) else {
        return false;
    };
    let Some((height, rest)) = read_u32(rest) else {
        return false;
    };
    let Some((row, rest)) = read_u32(rest) else {
        return false;
    };
    let Some((radius, pixels)) = read_f64(rest) else {
        return false;
    };
    let Some(result) = mask(pixels, width, height, row, radius) else {
        return false;
    };
    if result.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&result);
    true
}

fn frost_eroded(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((width, rest)) = read_u32(input) else {
        return false;
    };
    let Some((height, rest)) = read_u32(rest) else {
        return false;
    };
    let Some((radius, values)) = read_f64(rest) else {
        return false;
    };
    if width.checked_mul(height) != Some(values.len()) || values.len() != output.len() {
        return false;
    }
    let result = eroded(values.to_vec(), width, height, radius);
    if result.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&result);
    true
}

loom_bridge::border! {
    fill telegram_frost_mask = frost_mask;
    fill telegram_frost_eroded = frost_eroded;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn masks_and_erodes_through_border() {
        let mut input = Vec::new();
        input.extend_from_slice(&4u32.to_le_bytes());
        input.extend_from_slice(&4u32.to_le_bytes());
        input.extend_from_slice(&16u32.to_le_bytes());
        input.extend_from_slice(&1.0f64.to_le_bytes());
        input.extend(std::iter::repeat_n(255u8, 64));
        let mut out = vec![0u8; 64];
        assert!(frost_mask(0, &input, &mut out));
        assert_eq!(out[3], 0);
        assert_eq!(out[(1 * 4 + 1) * 4 + 3], 255);

        let mut e_in = Vec::new();
        e_in.extend_from_slice(&4u32.to_le_bytes());
        e_in.extend_from_slice(&4u32.to_le_bytes());
        e_in.extend_from_slice(&1.0f64.to_le_bytes());
        e_in.extend(std::iter::repeat_n(255u8, 16));
        let mut e_out = vec![0u8; 16];
        assert!(frost_eroded(0, &e_in, &mut e_out));
        assert_eq!(e_out[0], 0);
        assert_eq!(e_out[5], 255);
    }
}
