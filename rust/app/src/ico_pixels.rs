use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_image_wire::valid_frame;
use telegram_png_pixels::ico::{decode, frame_count};

const FLAG_FRAME_INDEX: u64 = 1 << 63;
const FLAG_TARGET_SIZE: u64 = 1 << 62;
const LIMIT_MASK: u64 = (1 << 62) - 1;

fn preview(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| picture(flags, input, loom_wire_bytes::inflate_zlib))
}

fn picture(flags: u64, input: &[u8], inflate_zlib: impl FnOnce(&[u8], usize) -> Option<Vec<u8>>) -> Option<Vec<u8>> {
    let pixel_limit = usize::try_from(flags & LIMIT_MASK).ok()?;
    let has_frame = flags & FLAG_FRAME_INDEX != 0;
    let has_target = flags & FLAG_TARGET_SIZE != 0;
    if has_frame && has_target {
        return None;
    }
    let (target, frame_index, payload) = if has_frame {
        let (raw, rest) = input.split_first_chunk::<4>()?;
        (None, Some(u32::from_le_bytes(*raw) as usize), rest)
    } else if has_target {
        let (raw, rest) = input.split_first_chunk::<16>()?;
        let w = f64::from_le_bytes(raw[0..8].try_into().ok()?);
        let h = f64::from_le_bytes(raw[8..16].try_into().ok()?);
        (Some((w, h)), None, rest)
    } else {
        (None, None, input)
    };
    let count = u32::try_from(frame_count(payload)?).ok()?;
    if let Some(index) = frame_index {
        valid_frame(index.try_into().ok()?, count.into()).then_some(())?;
    }
    let mut picture = decode(payload, target, pixel_limit, frame_index, inflate_zlib)?;
    let width = u32::try_from(picture.width).ok()?;
    let height = u32::try_from(picture.height).ok()?;
    picture.rgba.reserve_exact(12);
    picture.rgba.extend_from_slice(&width.to_le_bytes());
    picture.rgba.extend_from_slice(&height.to_le_bytes());
    picture.rgba.extend_from_slice(&count.to_le_bytes());
    Some(picture.rgba)
}

loom_bridge::border! {
    answer telegram_ico_preview = preview;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_and_decodes_ico_frames_through_the_border() {
        let mut icon = vec![0, 0, 1, 0, 1, 0, 2, 1, 0, 0, 1, 0, 32, 0, 56, 0, 0, 0, 22, 0, 0, 0];
        icon.extend_from_slice(&[40, 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 1, 0, 32, 0]);
        icon.extend_from_slice(&[0; 24]);
        icon.extend_from_slice(&[0, 0, 255, 255, 255, 0, 0, 128]);
        icon.extend_from_slice(&[0; 8]);
        let refused = bytes(|| None);
        assert_eq!(preview(1 << 20, b"nope"), refused);
        let text = format!("{:?}", preview(4, &icon));
        let id: u64 = text.split(['{', ':', ',']).nth(2).unwrap().trim().parse().unwrap();
        let reply = loom_bridge::find::<Vec<u8>>(id).unwrap();
        assert_eq!(&reply[reply.len() - 12..], [2, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]);
        assert_eq!(preview(0, &icon), refused);
        assert_eq!(preview(1, &icon), refused);
        assert_ne!(preview(2, &icon), refused);
        assert_eq!(preview(FLAG_FRAME_INDEX | FLAG_TARGET_SIZE | 4, &icon), refused);
        let mut with_frame = 0u32.to_le_bytes().to_vec();
        with_frame.extend_from_slice(&icon);
        assert_ne!(preview(FLAG_FRAME_INDEX | 4, &with_frame), refused);
        let mut bad_frame = 1u32.to_le_bytes().to_vec();
        bad_frame.extend_from_slice(&icon);
        assert_eq!(preview(FLAG_FRAME_INDEX | 4, &bad_frame), refused);
    }

    #[test]
    fn a_frame_past_the_service_limit_is_refused_before_it_is_decoded() {
        let cases = include_bytes!("../../png-pixels/tests/swift.bin");
        let length = u32::from_be_bytes(cases[..4].try_into().unwrap()) as usize;
        let png = &cases[4..4 + length];
        for (frames, index, is_decoded) in [(4096u32, 4095u32, true), (4096, 4096, false), (4097, 0, false)] {
            let mut request = index.to_le_bytes().to_vec();
            request.extend_from_slice(&[0, 0, 1, 0]);
            request.extend_from_slice(&(frames as u16).to_le_bytes());
            for _ in 0..frames {
                request.extend_from_slice(&[1, 1, 0, 0, 1, 0, 32, 0]);
                request.extend_from_slice(&(length as u32).to_le_bytes());
                request.extend_from_slice(&(6 + 16 * frames).to_le_bytes());
            }
            request.extend_from_slice(png);
            let mut decoded = 0;
            let reply = picture(FLAG_FRAME_INDEX | 4, &request, |data, size| {
                decoded += 1;
                loom_wire_bytes::inflate_zlib(data, size)
            });
            assert_eq!((reply.is_some(), decoded), (is_decoded, usize::from(is_decoded)), "{frames} {index}");
        }
    }
}
