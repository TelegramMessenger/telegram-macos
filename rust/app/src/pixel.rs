use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_pixel_buffer::{Format, Layout, OverlayInto};

enum Mode {
    Pixels,
    Dim(f64),
    Mask(f64),
}

struct Plan {
    width: usize,
    bytes_per_row: usize,
    format: Format,
    opaque: bool,
    mode: Mode,
    output_len: usize,
}

fn format(code: u64) -> Option<Format> {
    match code {
        0 => Some(Format::Rgba8),
        1 => Some(Format::Bgra8),
        2 => Some(Format::Rgba16),
        3 => Some(Format::Rgba16Float),
        _ => None,
    }
}

fn numbers(input: &[u8]) -> Option<[u64; 7]> {
    let (words, []) = input.as_chunks::<8>() else {
        return None;
    };
    let &[a, b, c, d, e, f, g] = words else {
        return None;
    };
    Some([a, b, c, d, e, f, g].map(u64::from_ne_bytes))
}

pub fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |plan: &Plan| plan.output_len,
        || {
            let [width, height, bytes_per_row, fmt, opaque, mode, opacity] = numbers(input)?;
            let layout = Layout {
                width: width.try_into().ok()?,
                height: height.try_into().ok()?,
                bytes_per_row: bytes_per_row.try_into().ok()?,
                offset: 0,
                format: format(fmt)?,
                opaque: match opaque {
                    0 => false,
                    1 => true,
                    _ => return None,
                },
            };
            let opacity = f64::from_bits(opacity);
            let (mode, output_len) = match mode {
                0 => (Mode::Pixels, layout.pixels_output_len()?),
                1 => (Mode::Dim(opacity), layout.black_overlay_output_len(opacity, false)?),
                2 => (Mode::Mask(opacity), layout.black_overlay_output_len(opacity, true)?),
                _ => return None,
            };
            Some(Plan {
                width: layout.width,
                bytes_per_row: layout.bytes_per_row,
                format: layout.format,
                opaque: layout.opaque,
                mode,
                output_len,
            })
        },
    )
}

pub fn rows(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(plan) = find::<Plan>(id) else {
        return false;
    };
    if plan.output_len == 0 || input.is_empty() || input.len() % plan.bytes_per_row != 0 {
        return false;
    }
    let layout = Layout {
        width: plan.width,
        height: input.len() / plan.bytes_per_row,
        bytes_per_row: plan.bytes_per_row,
        offset: 0,
        format: plan.format,
        opaque: plan.opaque,
    };
    match plan.mode {
        Mode::Pixels => layout.pixels_into(input, output) == Some(output.len()),
        Mode::Dim(opacity) => {
            layout.black_overlay_into(input, opacity, false, output)
                == Some(OverlayInto::Written(output.len()))
        }
        Mode::Mask(opacity) => {
            layout.black_overlay_into(input, opacity, true, output)
                == Some(OverlayInto::Written(output.len()))
        }
    }
}

pub fn mirror(layout: u64, input: &[u8], output: &mut [u8]) -> bool {
    telegram_pixel_buffer::mirror_frame_rows(input, output, layout as u32 as usize, (layout >> 32) as usize)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack(words: [u64; 7]) -> Vec<u8> {
        words.into_iter().flat_map(u64::to_ne_bytes).collect()
    }

    fn opened(words: [u64; 7]) -> Option<(u64, usize)> {
        let answer = open(0, &pack(words));
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        let mut parts = text.split(['{', ':', ',']);
        let id = parts.nth(2)?.trim().parse().ok()?;
        let length = parts.nth(1)?.trim().parse().ok()?;
        Some((id, length))
    }

    #[test]
    fn bad_headers_and_limits_are_refused() {
        assert!(opened([0, 1, 4, 0, 0, 0, 0]).is_none());
        assert!(opened([1, 1, 3, 0, 0, 0, 0]).is_none());
        assert!(opened([1, 1, 8, 3, 0, 0, 0]).is_none());
        assert!(opened([1, 1, 4, 4, 0, 0, 0]).is_none());
        assert!(opened([1, 1, 4, 0, 2, 0, 0]).is_none());
        assert!(opened([1, 1, 4, 0, 0, 3, 0]).is_none());
        assert!(opened([1, 1, 4, 0, 0, 1, f64::NAN.to_bits()]).is_none());
        assert!(opened([4097, 4096, 4097 * 4, 0, 0, 1, 0.5f64.to_bits()]).is_none());
        assert!(open(0, &[0; 55]).state != 0);
    }

    #[test]
    fn mirror_uses_the_stride_in_the_high_word() {
        let row = [1, 2, 3, 4, 5, 6, 7, 8, 9];
        let mut out = [0; 9];
        assert!(mirror(9 << 32 | 2, &row, &mut out));
        assert_eq!(out, [5, 6, 7, 8, 1, 2, 3, 4, 9]);
        assert!(!mirror(2 << 32 | 9, &row, &mut out));
    }

    #[test]
    fn rows_convert_and_refuse_wrong_lengths() {
        let (plan, len) = opened([2, 1, 8, 1, 0, 0, 0]).unwrap();
        assert_eq!(len, 8);
        let input = [30, 20, 10, 40, 70, 60, 50, 80];
        let mut output = [0; 8];
        assert!(rows(plan, &input, &mut output));
        assert_eq!(output, [10, 20, 30, 40, 50, 60, 70, 80]);
        assert!(!rows(plan, &input[..7], &mut output));
        assert!(!rows(plan, &input, &mut output[..4]));
        assert!(!rows(u64::MAX, &input, &mut output));
        let (orig, orig_len) = opened([2, 1, 8, 0, 0, 1, 0.0f64.to_bits()]).unwrap();
        assert_eq!(orig_len, 0);
        assert!(!rows(orig, &input, &mut output));
    }
}
