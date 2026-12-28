use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_theme_design::{Base, Color, Design, Theme, Tint};

fn read_u32(bytes: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_ne_bytes(bytes.get(at..at + 4)?.try_into().ok()?))
}

fn read_f64(bytes: &[u8], at: usize) -> Option<f64> {
    Some(f64::from_ne_bytes(bytes.get(at..at + 8)?.try_into().ok()?))
}

fn write_u32(bytes: &mut [u8], at: usize, value: u32) {
    bytes[at..at + 4].copy_from_slice(&value.to_ne_bytes());
}

fn decode_tint(flags: u64) -> Option<Tint> {
    match (flags >> 4) & 3 {
        0 => Some(Tint::Neutral),
        1 => Some(Tint::Soft),
        2 => Some(Tint::Rich),
        _ => None,
    }
}

fn plan(flags: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(tint) = decode_tint(flags) else {
        return false;
    };
    if input.len() < 8 || (input.len() - 8) % 4 != 0 || output.len() < 28 || output.len() % 4 != 0 {
        return false;
    }
    let has_accent = (flags & 1) != 0;
    let dark = (flags & 2) != 0;
    let classic = (flags & 4) != 0;
    let tinted = (flags & 8) != 0;
    let accent_raw = read_u32(input, 0).unwrap();
    let base_accent = read_u32(input, 4).unwrap();
    let bubble_count = (input.len() - 8) / 4;
    let mut bubbles = Vec::with_capacity(bubble_count);
    for index in 0..bubble_count {
        bubbles.push(read_u32(input, 8 + index * 4).unwrap());
    }
    let design = Design::new(
        Theme { accent: has_accent.then_some(accent_raw), bubbles: &bubbles, tint, colors: &[] },
        Base { accent: base_accent, dark, classic, tinted },
    );
    let wallpaper = design.wallpaper();
    let max_bubbles = (output.len() - 28) / 4;
    if design.bubbles.len() > max_bubbles {
        return false;
    }
    write_u32(output, 0, design.accent);
    write_u32(output, 4, u32::from(design.use_palette_tint));
    for (index, &color) in wallpaper.iter().enumerate() {
        write_u32(output, 8 + index * 4, color);
    }
    write_u32(output, 24, design.bubbles.len() as u32);
    for (index, &color) in design.bubbles.iter().enumerate() {
        write_u32(output, 28 + index * 4, color);
    }
    true
}

fn read_str<'a>(bytes: &'a [u8], at: &mut usize) -> Option<&'a str> {
    let len = read_u32(bytes, *at)? as usize;
    *at += 4;
    let slice = bytes.get(*at..*at + len)?;
    *at += len;
    std::str::from_utf8(slice).ok()
}

fn design_text(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let tint = decode_tint(flags)?;
        let has_accent = (flags & 1) != 0;
        let dark = (flags & 2) != 0;
        let classic = (flags & 4) != 0;
        let tinted = (flags & 8) != 0;
        let accent_raw = read_u32(input, 0)?;
        let base_accent = read_u32(input, 4)?;
        let mut at = 8;
        let base_text = read_str(input, &mut at)?;
        let spec_count = read_u32(input, at)? as usize;
        at += 4;
        let mut spec_colors: Vec<(&str, u32)> = Vec::with_capacity(spec_count.min(4096));
        for _ in 0..spec_count {
            let name = read_str(input, &mut at)?;
            let color = read_u32(input, at)?;
            at += 4;
            spec_colors.push((name, color));
        }
        let palette_count = read_u32(input, at)? as usize;
        at += 4;
        let mut palette_colors: Vec<Color<'_>> = Vec::with_capacity(palette_count.min(4096));
        for _ in 0..palette_count {
            let name = read_str(input, &mut at)?;
            let has_rgba = *input.get(at)? != 0;
            at += 1;
            let rgba = if has_rgba {
                let value = [read_f64(input, at)?, read_f64(input, at + 8)?, read_f64(input, at + 16)?, read_f64(input, at + 24)?];
                at += 32;
                Some(value)
            } else {
                None
            };
            palette_colors.push((name, rgba));
        }
        if at != input.len() {
            return None;
        }
        let design = Design::new(
            Theme { accent: has_accent.then_some(accent_raw), bubbles: &[], tint, colors: &spec_colors },
            Base { accent: base_accent, dark, classic, tinted },
        );
        Some(design.text(base_text, &palette_colors).into_bytes())
    })
}

loom_bridge::border! {
    fill telegram_theme_design_plan = plan;
}

loom_bridge::border! {
    answer telegram_theme_design_text = design_text;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plans_and_formats_theme_through_border() {
        let mut input = Vec::new();
        input.extend_from_slice(&0x00aaf_fu32.to_ne_bytes());
        input.extend_from_slice(&0xffee00u32.to_ne_bytes());
        let mut out = [0u8; 36];
        assert!(plan(1 | (1 << 4), &input, &mut out));
        assert_eq!(read_u32(&out, 0), Some(0x0094e0));
        assert_eq!(read_u32(&out, 24), Some(2));
        assert_eq!(read_u32(&out, 28), Some(0x008bc0));
        assert_eq!(read_u32(&out, 32), Some(0x1670c4));
    }
}
