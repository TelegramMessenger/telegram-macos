use std::io::Write;

fn stored(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    let ([0x78, 1, 1, lo, hi, a, b], rest) = input.split_first_chunk::<7>()? else { return None };
    if u16::from_le_bytes([*lo, *hi]) as usize != expected || [*a, *b] != [!*lo, !*hi] {
        return None;
    }
    rest.get(..expected).map(<[u8]>::to_vec)
}

fn main() -> std::io::Result<()> {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    let cases = std::fs::read(&args[0])?;
    let mut output = std::io::BufWriter::new(std::fs::File::create(&args[1])?);
    let mut rest = &cases[..];
    while let Some((header, tail)) = rest.split_first_chunk::<8>() {
        let [a, b, c, d, e, f, g, h] = *header;
        let length = u32::from_le_bytes([a, b, c, d]) as usize;
        let limit = u32::from_le_bytes([e, f, g, h]) as usize;
        let (file, tail) = tail.split_at(length);
        rest = tail;
        match telegram_png_pixels::decode(file, limit, None, |_| true, stored) {
            Some(picture) => {
                output.write_all(&[1])?;
                output.write_all(&(picture.width as u32).to_le_bytes())?;
                output.write_all(&(picture.height as u32).to_le_bytes())?;
                output.write_all(&picture.rgba)?;
            }
            None => output.write_all(&[0])?,
        }
    }
    output.flush()
}
