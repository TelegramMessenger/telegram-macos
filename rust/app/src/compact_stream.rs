pub fn map(old_len: u64, input: &[u8], output: &mut [u8]) -> bool {
    telegram_compact_rows::map_prefix(old_len, input, output)
}
