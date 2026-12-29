use telegram_call_parts::Film;
fn film(id: u64, bytes: &[u8], output: &mut [u8]) -> bool {
    id == 0 && output.is_empty() && Film::validates(bytes)
}
loom_bridge::border! { fill telegram_call_film_validate = film; }
