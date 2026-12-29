pub fn raster(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    id == 0 && telegram_formula_raster::raster_packed(input, output).is_some()
}
