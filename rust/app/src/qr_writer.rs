use loom_bridge::{LoomBridgeAnswer, keep};
use telegram_qr_writer::{Code, Correction};

fn correction(level: u64) -> Option<Correction> {
    match level {
        0 => Some(Correction::Low),
        1 => Some(Correction::Medium),
        2 => Some(Correction::Quartile),
        3 => Some(Correction::High),
        _ => None,
    }
}

fn pack(code: Code) -> Option<Vec<u8>> {
    let size = code.size();
    let side = u8::try_from(size).ok()?;
    let bits = size.checked_mul(size)?;
    let mut out = vec![0u8; 1 + bits.div_ceil(8)];
    out[0] = side;
    for y in 0..size {
        for x in 0..size {
            if code.is_dark(x, y) {
                let index = y * size + x;
                out[1 + (index >> 3)] |= 1 << (index & 7);
            }
        }
    }
    Some(out)
}

fn write_text(level: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(Vec::len, || {
        let level = correction(level)?;
        let text = std::str::from_utf8(input).ok()?;
        pack(Code::new(text, level)?)
    })
}

fn write_bytes(level: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(Vec::len, || {
        let level = correction(level)?;
        pack(Code::from_bytes(input, level)?)
    })
}

fn mesh_background(height: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (words, []) = input.as_chunks::<8>() else { return false };
    let Ok(words) = <&[_; 45]>::try_from(words) else { return false };
    let values = words.map(f64::from_ne_bytes);
    let (colors, points) = values.split_at(27);
    let (Ok(colors), Ok(points), Ok(height)) = (
        colors.as_chunks::<3>().0.try_into(),
        points.as_chunks::<2>().0.try_into(),
        usize::try_from(height),
    ) else { return false };
    let Some(pixels) = telegram_qr_writer::mesh_background(colors, points, height) else { return false };
    if pixels.len() != output.len() {
        return false;
    }
    output.copy_from_slice(&pixels);
    true
}

loom_bridge::border! {
    fill telegram_qr_mesh_background = mesh_background;
}

loom_bridge::border! {
    answer telegram_qr_write_text = write_text;
    answer telegram_qr_write_bytes = write_bytes;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    #[test]
    fn mesh_checks_dimensions_and_samples() {
        let mut out = [0; 79 * 2 * 4];
        assert!(mesh_background(2, &[0; 360], &mut out));
        assert_eq!(out, [0, 0, 0, 255].repeat(158).as_slice());
        assert!(!mesh_background(2, &[0; 360], &mut out[1..]));
        assert!(!mesh_background(2, &[0; 359], &mut out));
        assert!(!mesh_background(2, &[0; 361], &mut out));
        assert!(!mesh_background(u64::MAX, &[0; 360], &mut out));
        assert!(!mesh_background(2, &f64::NAN.to_ne_bytes().repeat(45), &mut out));
    }

    #[test]
    fn qr_writer_border_validates_levels_and_encodes() {
        assert!(id(write_text(4, b"a")).is_none());
        assert!(id(write_text(0, b"")).is_none());
        assert!(id(write_text(0, "Привет".as_bytes())).is_none());
        assert!(id(write_text(2, "https://t.me/telegram".as_bytes())).is_some());
        assert!(id(write_bytes(0, b"a")).is_some());
        assert!(id(write_bytes(0, &[])).is_none());
    }
}
