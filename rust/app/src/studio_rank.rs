pub fn map(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    id == 0 && telegram_studio_lookup::map_rank(input, output)
}
