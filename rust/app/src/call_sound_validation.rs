use telegram_call_parts::Sound;
fn validates(id: u64, bytes: &[u8], output: &mut [u8]) -> bool {
    id == 0 && output.is_empty() && Sound::validates(bytes)
}
loom_bridge::border! { fill telegram_call_sound_validate = validates; }
