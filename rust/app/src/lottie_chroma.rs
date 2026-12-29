fn ranges(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() || output.len() != 4 * 1024 {
        return false;
    }
    for (count, bytes) in telegram_lottie_chroma::wide_runs(f64::from_bits(id))
        .into_iter()
        .zip(output.chunks_exact_mut(4))
    {
        bytes.copy_from_slice(&count.to_le_bytes());
    }
    true
}

loom_bridge::border! { fill telegram_lottie_chroma_ranges = ranges; }

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn exact_boundary_sizes_and_counts() {
        let mut output = [0; 4096];
        assert!(!ranges(0, &[1], &mut output));
        assert!(!ranges(0, &[], &mut output[..4095]));
        assert!(!ranges(0, &[], &mut [0; 4097]));
        assert!(ranges(0, &[], &mut output));
        assert_eq!(output[512 * 4..512 * 4 + 4], 65536u32.to_le_bytes());
        assert_eq!(output.chunks_exact(4).map(|v| u32::from_le_bytes(v.try_into().unwrap())).sum::<u32>(),65536);
    }
}
