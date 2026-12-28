pub fn map(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    id == 0 && telegram_storage_usage::row_order_wire(input, output)
}
