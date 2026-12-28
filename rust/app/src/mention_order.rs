pub fn map(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    id == 0 && telegram_mention_order::map_prepared(input, output)
}
