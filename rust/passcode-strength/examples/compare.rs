use std::io::{Read, Write};

fn main() -> std::io::Result<()> {
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input)?;
    let (mut rest, mut output) = (&input[..], Vec::new());
    while let Some((length, after)) = rest.split_first_chunk() {
        let (text, after) = after.split_at(u32::from_le_bytes(*length) as usize);
        let text = std::str::from_utf8(text).map_err(std::io::Error::other)?;
        output.push(telegram_passcode_strength::level(text));
        output.extend(telegram_passcode_strength::bits(text).to_bits().to_le_bytes());
        rest = after;
    }
    std::io::stdout().write_all(&output)
}
