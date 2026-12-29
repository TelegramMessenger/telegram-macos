use std::io::Write;
use telegram_png_pixels::ico::{decode, frame_count};

fn stored(input: &[u8], expected: usize) -> Option<Vec<u8>> {
    let ([0x78, 1, 1, lo, hi, a, b], rest) = input.split_first_chunk::<7>()? else { return None };
    if u16::from_le_bytes([*lo, *hi]) as usize != expected || [*a, *b] != [!*lo, !*hi] {
        return None;
    }
    let (raw, check) = rest.split_at_checked(expected)?;
    let (s1, s2) = raw.iter().fold((1u32, 0u32), |(a, b), &v| {
        let a = (a + u32::from(v)) % 65521;
        (a, (b + a) % 65521)
    });
    (check == (s2 << 16 | s1).to_be_bytes()).then(|| raw.to_vec())
}

fn main() -> std::io::Result<()> {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    let cases = std::fs::read(&args[0])?;
    let mut output = std::io::BufWriter::new(std::fs::File::create(&args[1])?);
    let mut rest = &cases[..];
    while let Some((header, tail)) = rest.split_first_chunk::<29>() {
        let length = u32::from_le_bytes(header[0..4].try_into().unwrap()) as usize;
        let limit = u32::from_le_bytes(header[4..8].try_into().unwrap()) as usize;
        let mode = header[8];
        let frame_raw = i32::from_le_bytes(header[9..13].try_into().unwrap());
        let target_w = f64::from_le_bytes(header[13..21].try_into().unwrap());
        let target_h = f64::from_le_bytes(header[21..29].try_into().unwrap());
        let (file, tail) = tail.split_at(length);
        rest = tail;
        match frame_count(file) {
            Some(total) => {
                output.write_all(&[1])?;
                output.write_all(&(total as u32).to_le_bytes())?;
            }
            None => {
                output.write_all(&[0])?;
                continue;
            }
        }
        let target = if mode & 1 != 0 { Some((target_w, target_h)) } else { None };
        let frame_index = if mode & 2 != 0 {
            if frame_raw < 0 {
                output.write_all(&[0])?;
                continue;
            }
            Some(frame_raw as usize)
        } else {
            None
        };
        match decode(file, target, limit, frame_index, stored) {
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
