use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use open_type::OwnedOutlines;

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
        assert!(!outlines_header(0, &[], &mut [0; 8]));
        assert!(!outlines_glyph(0, &[0; 2], &mut [0; 4]));
        assert!(!outlines_advance(0, &[0; 2], &mut [0; 4]));
        assert!(!outlines_kerning(0, &[0; 4], &mut [0; 4]));
    }
}
