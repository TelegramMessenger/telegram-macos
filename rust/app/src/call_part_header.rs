use telegram_call_parts::compact_header;
fn header(remaining: u64, bytes: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 41 { return false; }
    let Some((container, rotation, offset)) = compact_header(remaining, bytes) else { return false; };
    let Ok(offset) = u32::try_from(offset) else { return false; };
    output[..4].copy_from_slice(&offset.to_be_bytes());
    output[4..8].copy_from_slice(&rotation.to_be_bytes());
    output[8] = container.len() as u8;
    output[9..9+container.len()].copy_from_slice(container.as_bytes());
    true
}
loom_bridge::border! {
    fill telegram_call_part_header = header;
}
