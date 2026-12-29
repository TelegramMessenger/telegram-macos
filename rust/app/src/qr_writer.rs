use loom_bridge::{LoomBridgeAnswer, keep};
use telegram_qr_writer::{Code, Correction, Palette, Rgb, blend, ink, oklab, pastel};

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

fn doubles<const N: usize>(input: &[u8]) -> Option<[f64; N]> {
    let (words, []) = input.as_chunks::<8>() else { return None };
    Some(<[_; N]>::try_from(words).ok()?.map(f64::from_ne_bytes))
}

fn fill(output: &mut [u8], bytes: &[u8]) -> Option<()> {
    (output.len() == bytes.len()).then(|| output.copy_from_slice(bytes))
}

fn mesh_background(height: u64, input: &[u8], output: &mut [u8]) -> Option<()> {
    let values = doubles::<45>(input)?;
    let (colors, points) = values.split_at(27);
    let colors: &[Rgb; 9] = colors.as_chunks().0.try_into().ok()?;
    let points = points.as_chunks().0.try_into().ok()?;
    fill(output, &telegram_qr_writer::mesh_background(&colors.map(oklab), points, height.try_into().ok()?)?)
}

fn color(rule: u64, input: &[u8], output: &mut [u8]) -> Option<()> {
    let color = match rule {
        0 => ink(doubles(input)?),
        1 => pastel(doubles(input)?),
        2 => {
            let [r, g, b, r2, g2, b2, t] = doubles(input)?;
            blend([r, g, b], [r2, g2, b2], t)
        }
        _ => return None,
    };
    fill(output, color.map(f64::to_ne_bytes).as_flattened())
}

fn palette(input: &[u8], output: &mut [u8]) -> Option<()> {
    let (words, []) = input.as_chunks::<4>() else { return None };
    let palette = match *words {
        [center, edge] => Palette::profile(u32::from_ne_bytes(center), u32::from_ne_bytes(edge)),
        [center, edge, pattern, text] => {
            let [center, edge, pattern, text] = [center, edge, pattern, text].map(u32::from_ne_bytes);
            Palette::backdrop(center, edge, pattern, text)
        }
        _ => return None,
    };
    let values: Vec<_> = palette.colors.iter().chain([&palette.ink]).flatten().map(|v| v.to_ne_bytes()).collect();
    fill(output, values.as_flattened())
}

fn swatch(side: u64, input: &[u8], output: &mut [u8]) -> Option<()> {
    let values = doubles::<27>(input)?;
    let side = usize::try_from(side).ok()?;
    if side.checked_mul(side)?.checked_mul(4)? != output.len() {
        return None;
    }
    fill(output, &telegram_qr_writer::swatch(values.as_chunks().0.try_into().ok()?, side)?)
}

loom_bridge::border! {
    fill telegram_qr_mesh_background = |height, input, output| mesh_background(height, input, output).is_some();
    fill telegram_qr_color = |rule, input, output| color(rule, input, output).is_some();
    fill telegram_qr_palette = |_, input, output| palette(input, output).is_some();
    fill telegram_qr_swatch = |side, input, output| swatch(side, input, output).is_some();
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
        id.filter(|_| answer.state == 0)
    }

    #[test]
    fn mesh_checks_dimensions_and_samples() {
        let mut out = [0; 79 * 2 * 4];
        assert!(mesh_background(2, &[0; 360], &mut out).is_some());
        assert_eq!(out, [0, 0, 0, 255].repeat(158).as_slice());
        assert!(mesh_background(2, &[0; 360], &mut out[1..]).is_none());
        assert!(mesh_background(2, &[0; 359], &mut out).is_none());
        assert!(mesh_background(2, &[0; 361], &mut out).is_none());
        assert!(mesh_background(u64::MAX, &[0; 360], &mut out).is_none());
        assert!(mesh_background(2, &f64::NAN.to_ne_bytes().repeat(45), &mut out).is_none());
    }

    #[test]
    fn colors_check_sizes_and_rules() {
        let mut out = [0; 24];
        assert!(color(0, &[0; 24], &mut out).is_some());
        assert!(color(1, &[0; 24], &mut out).is_some());
        assert_eq!(out, 0.8_f64.to_ne_bytes().repeat(3).as_slice());
        assert!(color(2, &[0; 56], &mut out).is_some());
        for (rule, count) in [(0, 0), (0, 23), (1, 56), (2, 24), (3, 24), (u64::MAX, 24)] {
            assert!(color(rule, &vec![0; count], &mut out).is_none(), "rule {rule}, {count} bytes");
        }
        assert!(color(0, &[0; 24], &mut out[1..]).is_none());
    }

    #[test]
    fn palettes_and_swatches_check_sizes() {
        let mut out = [0; 240];
        assert!(palette(&[0; 8], &mut out).is_some());
        assert!(palette(&[0; 16], &mut out).is_some());
        for count in [0, 4, 9, 12, 20] {
            assert!(palette(&vec![0; count], &mut out).is_none(), "{count} bytes");
        }
        assert!(palette(&[0; 8], &mut out[1..]).is_none());
        let mut pixels = [0; 64];
        assert!(swatch(4, &[0; 216], &mut pixels).is_some());
        assert!(swatch(4, &[0; 215], &mut pixels).is_none());
        assert!(swatch(3, &[0; 216], &mut pixels).is_none());
        assert!(swatch(1, &[0; 216], &mut pixels[..4]).is_none());
        assert!(swatch(0, &[0; 216], &mut []).is_none());
        assert!(swatch(u64::MAX, &[0; 216], &mut pixels).is_none());
        assert!(swatch(4, &f64::NAN.to_ne_bytes().repeat(27), &mut pixels).is_some());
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
