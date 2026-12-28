use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_svg::{
    Document, Error, Picture,
    color::{ColorPicture, Limits},
    is_acceptable, layout_of_slots, prepare, prepared_size,
};

const MOST_INPUT_BYTES: usize = 1 << 26;
const MOST_COLOR_BYTES: usize = 1 << 23;
const DEFAULT_PICTURE_LIMIT: usize = 1 << 29;

const TAG_REFUSED: u8 = 0;
const TAG_OK: u8 = 1;
const TAG_MEMORY_LIMIT: u8 = 2;
const TAG_LEFT_OUT: u8 = 3;

fn picture_limit(raw: u64) -> Option<usize> {
    if raw == 0 {
        None
    } else {
        let limit = usize::try_from(raw).unwrap_or(DEFAULT_PICTURE_LIMIT);
        Some(limit.min(DEFAULT_PICTURE_LIMIT))
    }
}

fn error_tag(error: Error) -> Vec<u8> {
    match error {
        Error::MemoryLimit => vec![TAG_MEMORY_LIMIT],
        Error::LeftOut => vec![TAG_LEFT_OUT],
        Error::Refused => vec![TAG_REFUSED],
    }
}

fn put_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn put_f32(out: &mut Vec<u8>, value: f32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn put_f64(out: &mut Vec<u8>, value: f64) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub fn tint(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(tint) = telegram_svg::color::parse_tint(input) else { return false };
    write_floats(tint, output)
}

pub fn transform(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let matrix = telegram_svg::color::Matrix::parse(input);
    write_floats([matrix.a, matrix.b, matrix.c, matrix.d, matrix.x, matrix.y], output)
}

fn write_floats<const N: usize>(values: [f32; N], output: &mut [u8]) -> bool {
    if output.len() != N * 4 {
        return false;
    }
    for (part, value) in output.as_chunks_mut::<4>().0.iter_mut().zip(values) {
        *part = value.to_ne_bytes();
    }
    true
}

pub fn preflight(flags: u64, input: &[u8], _output: &mut [u8]) -> bool {
    if input.len() > MOST_INPUT_BYTES {
        return false;
    }
    is_acceptable(input, flags & 1 != 0)
}

pub fn playback_validate(_id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 || input.len() > MOST_INPUT_BYTES {
        return false;
    }
    let Some((width, height)) = prepared_size(input) else {
        return false;
    };
    output[0..4].copy_from_slice(&width.to_le_bytes());
    output[4..8].copy_from_slice(&height.to_le_bytes());
    true
}

pub fn prepare_svg(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() > MOST_INPUT_BYTES {
            return Some(vec![TAG_REFUSED]);
        }
        match prepare(input, picture_limit(limit)) {
            Ok(prepared) => {
                let mut out = Vec::with_capacity(1 + prepared.len());
                out.push(TAG_OK);
                out.extend_from_slice(&prepared);
                Some(out)
            }
            Err(error) => Some(error_tag(error)),
        }
    })
}

pub fn picture_read(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() > MOST_INPUT_BYTES {
            return Some(vec![TAG_REFUSED]);
        }
        let hides_slots = (flags >> 63) != 0;
        let limit = picture_limit(flags & ((1u64 << 63) - 1));
        let picture = if hides_slots {
            Picture::read_without_slots(input, limit)
        } else {
            Picture::read(input, limit)
        };
        let picture = match picture {
            Ok(picture) => picture,
            Err(error) => return Some(error_tag(error)),
        };
        let header = 1 + 8 + 16;
        let total = header
            + picture.slots.len() * 32
            + picture.shapes.len() * 24
            + picture.paths.len() * 12
            + picture.points.len() * 4;
        let mut out = Vec::with_capacity(total);
        out.push(TAG_OK);
        put_f32(&mut out, picture.width);
        put_f32(&mut out, picture.height);
        put_u32(&mut out, u32::try_from(picture.slots.len()).ok()?);
        put_u32(&mut out, u32::try_from(picture.shapes.len()).ok()?);
        put_u32(&mut out, u32::try_from(picture.paths.len()).ok()?);
        put_u32(&mut out, u32::try_from(picture.points.len()).ok()?);
        for slot in &picture.slots {
            put_f64(&mut out, slot.x);
            put_f64(&mut out, slot.y);
            put_f64(&mut out, slot.width);
            put_f64(&mut out, slot.height);
        }
        for shape in &picture.shapes {
            put_u32(&mut out, u32::try_from(shape.paths.start).ok()?);
            put_u32(&mut out, u32::try_from(shape.paths.end).ok()?);
            put_f32(&mut out, shape.opacity);
            put_f32(&mut out, shape.stroke_width);
            put_f32(&mut out, shape.miter_limit);
            let bits = u8::from(shape.has_fill)
                | (u8::from(shape.has_stroke) << 1)
                | (u8::from(shape.is_even_odd) << 2);
            out.extend_from_slice(&[shape.cap, shape.join, bits, 0]);
        }
        for path in &picture.paths {
            put_u32(&mut out, u32::try_from(path.points.start).ok()?);
            put_u32(&mut out, u32::try_from(path.points.end).ok()?);
            put_u32(&mut out, u32::from(path.is_closed));
        }
        for &point in &picture.points {
            put_f32(&mut out, point);
        }
        Some(out)
    })
}

pub fn slots_layout(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() < 16 || input.len() - 16 > MOST_INPUT_BYTES {
            return Some(vec![TAG_REFUSED]);
        }
        let width = f64::from_le_bytes(input[0..8].try_into().ok()?);
        let height = f64::from_le_bytes(input[8..16].try_into().ok()?);
        let layout = match layout_of_slots(&input[16..], width, height, picture_limit(limit)) {
            Ok(layout) => layout,
            Err(error) => return Some(error_tag(error)),
        };
        let mut out = Vec::with_capacity(1 + 24 + 4 + layout.slots.len() * 32);
        out.push(TAG_OK);
        put_f64(&mut out, layout.scale);
        put_f64(&mut out, layout.x);
        put_f64(&mut out, layout.y);
        put_u32(&mut out, u32::try_from(layout.slots.len()).ok()?);
        for slot in &layout.slots {
            put_f64(&mut out, slot.x);
            put_f64(&mut out, slot.y);
            put_f64(&mut out, slot.width);
            put_f64(&mut out, slot.height);
        }
        Some(out)
    })
}

pub fn document_size(limit: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 12 || input.len() > MOST_INPUT_BYTES {
        return false;
    }
    match Document::read(input, picture_limit(limit)) {
        Ok(document) => {
            output[0..4].copy_from_slice(&document.width.to_le_bytes());
            output[4..8].copy_from_slice(&document.height.to_le_bytes());
            output[8..12].copy_from_slice(&0u32.to_le_bytes());
            true
        }
        Err(Error::MemoryLimit) => {
            output[0..4].copy_from_slice(&0f32.to_le_bytes());
            output[4..8].copy_from_slice(&0f32.to_le_bytes());
            output[8..12].copy_from_slice(&1u32.to_le_bytes());
            true
        }
        Err(_) => false,
    }
}

pub fn color_open(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |picture: &ColorPicture| usize::from(picture.size.is_some()),
        || {
            if input.len() > MOST_COLOR_BYTES {
                return None;
            }
            ColorPicture::read(input.to_vec()).ok()
        },
    )
}

pub fn color_size(id: u64, _input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 {
        return false;
    }
    let Some(picture) = find::<ColorPicture>(id) else {
        return false;
    };
    let Some([width, height]) = picture.size else {
        return false;
    };
    output[0..4].copy_from_slice(&width.to_le_bytes());
    output[4..8].copy_from_slice(&height.to_le_bytes());
    true
}

pub fn color_image(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() != 24 {
            return None;
        }
        let picture = find::<ColorPicture>(id)?;
        let scale = f64::from_le_bytes(input[0..8].try_into().ok()?);
        if !scale.is_finite() || scale <= 0.0 {
            return Some(vec![TAG_REFUSED]);
        }
        let work = usize::try_from(u64::from_le_bytes(input[8..16].try_into().ok()?))
            .unwrap_or(Limits::PICTURE.work)
            .min(Limits::PICTURE.work);
        let most_bytes = usize::try_from(u64::from_le_bytes(input[16..24].try_into().ok()?))
            .unwrap_or(Limits::PICTURE.bytes)
            .min(Limits::PICTURE.bytes);
        match picture.image_within(scale, Limits { work, bytes: most_bytes }) {
            Ok(image) => {
                let width = u32::try_from(image.width).ok()?;
                let height = u32::try_from(image.height).ok()?;
                let mut out = Vec::with_capacity(9 + image.pixels.len());
                out.push(TAG_OK);
                put_u32(&mut out, width);
                put_u32(&mut out, height);
                out.extend_from_slice(&image.pixels);
                Some(out)
            }
            Err(error) => Some(error_tag(error)),
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        format!("{answer:?}").ends_with("state: 0 }")
    }

    #[test]
    fn tint_and_transform_keep_component_order() {
        let mut color = [0; 16];
        assert!(tint(0, b"red", &mut color));
        assert_eq!(color, [0.0f32, 0.0, 1.0, 1.0].map(f32::to_ne_bytes).as_flattened());
        assert!(!tint(0, b"red", &mut color[1..]));
        assert!(!tint(0, b"#xxff00", &mut color));
        let mut matrix = [0; 24];
        assert!(transform(0, b"translate(4,5) scale(2,3)", &mut matrix));
        assert_eq!(matrix, [2.0f32, 0.0, 0.0, 3.0, 4.0, 5.0].map(f32::to_ne_bytes).as_flattened());
        assert!(!transform(0, b"", &mut matrix[1..]));
    }

    #[test]
    fn preflight_playback_prepare_and_color_check_bounds() {
        assert!(preflight(0, b"<svg/>", &mut []));
        assert!(!preflight(0, b"<!DOCTYPE svg><svg/>", &mut []));
        assert!(preflight(1, b"<!DOCTYPE svg><svg/>", &mut []));
        assert!(!preflight(1, b"<!ENTITY a 'b'><svg/>", &mut []));

        let mut size = [0u8; 8];
        assert!(!playback_validate(0, &[0; 4], &mut size));
        assert!(!playback_validate(0, &[0; 8], &mut [0; 4]));

        let svg = b"<svg viewBox=\"0 0 10 10\"><rect width=\"10\" height=\"10\" fill=\"#f00\"/></svg>";
        assert!(is_done(prepare_svg(0, svg)));
        assert!(is_done(picture_read(0, svg)));
        assert!(is_done(color_open(0, svg)));

        let mut doc_out = [0u8; 12];
        assert!(document_size(0, svg, &mut doc_out));
        assert_eq!(f32::from_le_bytes(doc_out[0..4].try_into().unwrap()), 10.0);
        assert!(!document_size(0, svg, &mut [0; 8]));
    }
}
