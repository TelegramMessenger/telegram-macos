pub fn map(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    id == 0 && telegram_plugin_composer::choice_wire(input, output)
}
