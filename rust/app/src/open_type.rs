use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use open_type::{Face, Font, FormulaFont, FormulaOutlineElement, OwnedOutlines, parse_names};

fn put_strings(out: &mut Vec<u8>, items: &[String]) {
    out.extend_from_slice(&(items.len() as u32).to_le_bytes());
    for item in items {
        out.extend_from_slice(&(item.len() as u32).to_le_bytes());
        out.extend_from_slice(item.as_bytes());
    }
}

pub fn names(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let parsed = parse_names(input);
        let mut out = Vec::new();
        put_strings(&mut out, &parsed.family);
        put_strings(&mut out, &parsed.style);
        put_strings(&mut out, &parsed.post_script);
        Some(out)
    })
}

pub fn font_create(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |font: &Font<'static>| font.glyph_names().len(),
        || {
            let faces = Face::faces(input);
            let face = faces.first()?;
            Some(Font::new(face)?.into_owned())
        },
    )
}

pub fn font_names(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let font = find::<Font<'static>>(id)?;
        let names = font.glyph_names();
        let mut out = Vec::new();
        out.extend_from_slice(&(names.len() as u32).to_le_bytes());
        let count_at = out.len();
        out.extend_from_slice(&0u32.to_le_bytes());
        let mut count = 0u32;
        for (index, name) in names.non_empty() {
            let Ok(idx) = u16::try_from(index) else {
                continue;
            };
            let Ok(len) = u16::try_from(name.len()) else {
                continue;
            };
            out.extend_from_slice(&idx.to_le_bytes());
            out.extend_from_slice(&len.to_le_bytes());
            out.extend_from_slice(name.as_bytes());
            count += 1;
        }
        out[count_at..count_at + 4].copy_from_slice(&count.to_le_bytes());
        Some(out)
    })
}

pub fn font_coverage(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let faces = Face::faces(input);
        let Some(face) = faces.first() else {
            return Some(Vec::new());
        };
        let map = Font::coverage(face);
        let mut out = Vec::with_capacity(map.len().saturating_mul(6));
        for (scalar, glyph) in map.iter() {
            out.extend_from_slice(&scalar.to_le_bytes());
            out.extend_from_slice(&glyph.to_le_bytes());
        }
        Some(out)
    })
}

pub fn font_glyph(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(raw) = <[u8; 4]>::try_from(input) else {
        return false;
    };
    let Some(ch) = char::from_u32(u32::from_le_bytes(raw)) else {
        return false;
    };
    if out.len() < 2 {
        return false;
    }
    let Some(font) = find::<Font<'static>>(id) else {
        return false;
    };
    let Some(glyph) = font.glyph(ch) else {
        return false;
    };
    out[..2].copy_from_slice(&glyph.to_le_bytes());
    true
}

pub fn font_advance(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(raw) = <[u8; 2]>::try_from(input) else {
        return false;
    };
    if out.len() < 8 {
        return false;
    }
    let Some(font) = find::<Font<'static>>(id) else {
        return false;
    };
    let value = font.advance(u16::from_le_bytes(raw));
    out[..8].copy_from_slice(&value.to_le_bytes());
    true
}

pub fn font_shape(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(text) = std::str::from_utf8(input) else {
        return false;
    };
    let Some(font) = find::<Font<'static>>(id) else {
        return false;
    };
    let Some(shaped) = font.shape(text) else {
        return false;
    };
    let Some(needed) = shaped
        .glyphs
        .len()
        .checked_mul(2)
        .and_then(|n| n.checked_add(12))
    else {
        return false;
    };
    if out.len() < needed {
        return false;
    }
    out[..8].copy_from_slice(&shaped.width.to_le_bytes());
    out[8..12].copy_from_slice(&(shaped.glyphs.len() as u32).to_le_bytes());
    for (index, glyph) in shaped.glyphs.into_iter().enumerate() {
        let at = 12 + index * 2;
        out[at..at + 2].copy_from_slice(&glyph.to_le_bytes());
    }
    true
}

pub fn formula_create(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |font: &FormulaFont<'static>| font.units_per_em(),
        || FormulaFont::from_owned(input.to_vec()),
    )
}

pub fn formula_glyph_named(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(name) = std::str::from_utf8(input) else {
        return false;
    };
    if out.len() < 2 {
        return false;
    }
    let Some(font) = find::<FormulaFont<'static>>(id) else {
        return false;
    };
    out[..2].copy_from_slice(&font.glyph_named(name).to_le_bytes());
    true
}

pub fn formula_name(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let raw = <[u8; 2]>::try_from(input).ok()?;
        let font = find::<FormulaFont<'static>>(id)?;
        Some(font.name(u16::from_le_bytes(raw)).as_bytes().to_vec())
    })
}

pub fn formula_glyph_index(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(raw) = <[u8; 4]>::try_from(input) else {
        return false;
    };
    let Some(ch) = char::from_u32(u32::from_le_bytes(raw)) else {
        return false;
    };
    if out.len() < 2 {
        return false;
    }
    let Some(font) = find::<FormulaFont<'static>>(id) else {
        return false;
    };
    out[..2].copy_from_slice(&font.glyph_index(ch).to_le_bytes());
    true
}

pub fn formula_glyph_char(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(text) = std::str::from_utf8(input) else {
        return false;
    };
    if out.len() < 2 {
        return false;
    }
    let Some(font) = find::<FormulaFont<'static>>(id) else {
        return false;
    };
    out[..2].copy_from_slice(&font.glyph(text).to_le_bytes());
    true
}

pub fn formula_advance(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(raw) = <[u8; 2]>::try_from(input) else {
        return false;
    };
    if out.len() < 4 {
        return false;
    }
    let Some(font) = find::<FormulaFont<'static>>(id) else {
        return false;
    };
    let Some(advance) = font.advance(u16::from_le_bytes(raw)) else {
        return false;
    };
    let Ok(value) = u32::try_from(advance) else {
        return false;
    };
    out[..4].copy_from_slice(&value.to_le_bytes());
    true
}

pub fn formula_metrics(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    if input.len() < 9 || out.len() < 40 {
        return false;
    }
    let Some(font) = find::<FormulaFont<'static>>(id) else {
        return false;
    };
    let kind = input[0];
    let size = f64::from_le_bytes([
        input[1], input[2], input[3], input[4], input[5], input[6], input[7], input[8],
    ]);
    let rest = &input[9..];
    let metrics = match kind {
        0 => {
            let Ok(raw) = <[u8; 2]>::try_from(rest) else {
                return false;
            };
            font.metrics_of_glyph(u16::from_le_bytes(raw), size)
        }
        1 => {
            let Ok(text) = std::str::from_utf8(rest) else {
                return false;
            };
            font.metrics_of_text(text, size)
        }
        _ => return false,
    };
    let values = [
        metrics.advance,
        metrics.bounds.x,
        metrics.bounds.y,
        metrics.bounds.width,
        metrics.bounds.height,
    ];
    for (index, value) in values.into_iter().enumerate() {
        let at = index * 8;
        out[at..at + 8].copy_from_slice(&value.to_le_bytes());
    }
    true
}

pub fn formula_outline(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let raw = <[u8; 6]>::try_from(input).ok()?;
        let glyph = u16::from_le_bytes([raw[0], raw[1]]);
        let mut steps = u32::from_le_bytes([raw[2], raw[3], raw[4], raw[5]]) as usize;
        let font = find::<FormulaFont<'static>>(id)?;
        let mut elements = Vec::with_capacity(24);
        if !font.outline_into(glyph, &mut steps, &mut elements) {
            return None;
        }
        let steps_out = u32::try_from(steps).ok()?;
        let mut out = Vec::with_capacity(4 + elements.len() * 25);
        out.extend_from_slice(&steps_out.to_le_bytes());
        for element in elements {
            match element {
                FormulaOutlineElement::Move(p) => {
                    out.push(0);
                    out.extend_from_slice(&p[0].to_le_bytes());
                    out.extend_from_slice(&p[1].to_le_bytes());
                }
                FormulaOutlineElement::Line(p) => {
                    out.push(1);
                    out.extend_from_slice(&p[0].to_le_bytes());
                    out.extend_from_slice(&p[1].to_le_bytes());
                }
                FormulaOutlineElement::Curve(a, b, p) => {
                    out.push(2);
                    for point in [a, b, p] {
                        out.extend_from_slice(&point[0].to_le_bytes());
                        out.extend_from_slice(&point[1].to_le_bytes());
                    }
                }
            }
        }
        Some(out)
    })
}

pub fn outlines_create(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_: &OwnedOutlines| 0, || OwnedOutlines::new(input.to_vec()))
}

pub fn outlines_header(id: u64, _: &[u8], out: &mut [u8]) -> bool {
    if out.len() < 12 {
        return false;
    }
    let Some(outlines) = find::<OwnedOutlines>(id) else {
        return false;
    };
    out[0..4].copy_from_slice(&outlines.ascent().to_le_bytes());
    out[4..8].copy_from_slice(&outlines.descent().to_le_bytes());
    out[8..12].copy_from_slice(&outlines.x_height().to_le_bytes());
    true
}

pub fn outlines_glyph(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(raw) = <[u8; 4]>::try_from(input) else {
        return false;
    };
    let Some(ch) = char::from_u32(u32::from_le_bytes(raw)) else {
        return false;
    };
    if out.len() < 4 {
        return false;
    }
    let Some(outlines) = find::<OwnedOutlines>(id) else {
        return false;
    };
    let Some(glyph) = outlines.glyph(ch).and_then(|g| u32::try_from(g).ok()) else {
        return false;
    };
    out[..4].copy_from_slice(&glyph.to_le_bytes());
    true
}

pub fn outlines_advance(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(raw) = <[u8; 4]>::try_from(input) else {
        return false;
    };
    if out.len() < 4 {
        return false;
    }
    let Some(outlines) = find::<OwnedOutlines>(id) else {
        return false;
    };
    let value = outlines.advance(u32::from_le_bytes(raw) as usize);
    out[..4].copy_from_slice(&value.to_le_bytes());
    true
}

pub fn outlines_kerning(id: u64, input: &[u8], out: &mut [u8]) -> bool {
    let Ok(raw) = <[u8; 8]>::try_from(input) else {
        return false;
    };
    if out.len() < 4 {
        return false;
    }
    let Some(outlines) = find::<OwnedOutlines>(id) else {
        return false;
    };
    let first = u32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]) as usize;
    let second = u32::from_le_bytes([raw[4], raw[5], raw[6], raw[7]]) as usize;
    let value = outlines.kerning(first, second);
    out[..4].copy_from_slice(&value.to_le_bytes());
    true
}

pub fn outlines_outline(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let raw = <[u8; 4]>::try_from(input).ok()?;
        let outlines = find::<OwnedOutlines>(id)?;
        let contours = outlines.outline(u32::from_le_bytes(raw) as usize);
        let mut out = Vec::new();
        out.extend_from_slice(&(contours.len() as u32).to_le_bytes());
        for contour in contours {
            out.extend_from_slice(&(contour.len() as u32).to_le_bytes());
            for point in contour {
                out.extend_from_slice(&point[0].to_le_bytes());
                out.extend_from_slice(&point[1].to_le_bytes());
            }
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn invalid_inputs_and_handles_are_refused() {
        assert!(!font_glyph(0, &[0, 0], &mut [0; 2]));
        assert!(!font_advance(0, &[0], &mut [0; 8]));
        assert!(!font_shape(0, &[0xFF], &mut [0; 16]));
        assert!(!formula_glyph_named(0, &[0xFF], &mut [0; 2]));
        assert!(!formula_metrics(0, &[0; 4], &mut [0; 40]));
        assert!(!outlines_header(0, &[], &mut [0; 8]));
        assert!(!outlines_glyph(0, &[0; 2], &mut [0; 4]));
        assert!(!outlines_advance(0, &[0; 2], &mut [0; 4]));
        assert!(!outlines_kerning(0, &[0; 4], &mut [0; 4]));
    }
}
