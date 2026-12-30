use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_photo_editing::{PhotoCut, Rect, Size, Turn};

pub(crate) fn words<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    let array: &[[u8; 8]; N] = chunks.try_into().ok()?;
    Some(array.map(u64::from_ne_bytes))
}

pub(crate) fn write_words(output: &mut [u8], values: &[u64]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() != values.len() {
        return false;
    }
    for (place, &value) in chunks.iter_mut().zip(values) {
        *place = value.to_ne_bytes();
    }
    true
}

fn decode_turn(raw: u64) -> Option<Option<Turn>> {
    match raw {
        0 => Some(None),
        1 => Some(Some(Turn::Right)),
        2 => Some(Some(Turn::Down)),
        3 => Some(Some(Turn::Left)),
        _ => None,
    }
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let [width, height, flags, x, y, w, h] = words::<7>(input)?;
            let turn = decode_turn(flags & 0xFF)?;
            let is_mirrored = ((flags >> 8) & 1) != 0;
            let crop = if ((flags >> 9) & 1) != 0 {
                Some(Rect::new(
                    f64::from_bits(x),
                    f64::from_bits(y),
                    f64::from_bits(w),
                    f64::from_bits(h),
                ))
            } else {
                None
            };
            PhotoCut::new(width as i64, height as i64, turn, is_mirrored, crop)
        },
    )
}

fn info(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Some(cut) = find::<PhotoCut>(id) else {
        return false;
    };
    let full = cut.full_size();
    let transform = cut.transform();
    let frame = cut.frame();
    write_words(
        output,
        &[
            cut.columns as u64,
            cut.rows as u64,
            full.width.to_bits(),
            full.height.to_bits(),
            transform.m11.to_bits(),
            transform.m12.to_bits(),
            transform.m21.to_bits(),
            transform.m22.to_bits(),
            transform.tx.to_bits(),
            transform.ty.to_bits(),
            frame.x.to_bits(),
            frame.y.to_bits(),
            frame.width.to_bits(),
            frame.height.to_bits(),
        ],
    )
}

fn equal(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !output.is_empty() {
        return false;
    }
    let Some([other]) = words::<1>(input) else {
        return false;
    };
    let (Some(left), Some(right)) = (find::<PhotoCut>(id), find::<PhotoCut>(other)) else {
        return false;
    };
    *left == *right
}

fn pixels(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(cut) = find::<PhotoCut>(id) else {
        return false;
    };
    cut.write_pixels(input, output).is_some()
}

fn size(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([width, height, turn]) = words::<3>(input) else {
        return false;
    };
    let Some(turn) = decode_turn(turn) else {
        return false;
    };
    let result = PhotoCut::size(
        Size::new(f64::from_bits(width), f64::from_bits(height)),
        turn,
    );
    write_words(output, &[result.width.to_bits(), result.height.to_bits()])
}

fn crop(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([x, y, w, h, fw, fh, tw, th]) = words::<8>(input) else {
        return false;
    };
    let Some(rect) = PhotoCut::crop(
        Rect::new(
            f64::from_bits(x),
            f64::from_bits(y),
            f64::from_bits(w),
            f64::from_bits(h),
        ),
        Size::new(f64::from_bits(fw), f64::from_bits(fh)),
        Size::new(f64::from_bits(tw), f64::from_bits(th)),
    ) else {
        return false;
    };
    write_words(
        output,
        &[
            rect.x.to_bits(),
            rect.y.to_bits(),
            rect.width.to_bits(),
            rect.height.to_bits(),
        ],
    )
}

loom_bridge::border! {
    answer telegram_photo_cut_open = open;
}

loom_bridge::border! {
    fill telegram_photo_cut_info = info;
    fill telegram_photo_cut_equal = equal;
    fill telegram_photo_cut_pixels = pixels;
    fill telegram_photo_cut_size = size;
    fill telegram_photo_cut_crop = crop;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    fn kept(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        (answer.state == 0).then_some(id)
    }

    #[test]
    fn bad_sizes_lengths_and_handles_are_refused() {
        assert!(kept(open(0, &[])).is_none());
        assert!(kept(open(0, &bytes(&[0, 2, 0, 0, 0, 0, 0]))).is_none());
        assert!(kept(open(0, &bytes(&[3, 2, 9, 0, 0, 0, 0]))).is_none());
        let id = kept(open(0, &bytes(&[3, 2, 1, 0, 0, 0, 0]))).unwrap();
        let mut out = vec![0u8; 24];
        assert!(!pixels(u64::MAX, &[0; 24], &mut out));
        assert!(!pixels(id, &[0; 20], &mut out));
        assert!(!pixels(id, &[0; 24], &mut [0; 20]));
        assert!(pixels(id, &[0; 24], &mut out));
        assert!(!info(id, &[1], &mut [0; 112]));
        assert!(!info(id, &[], &mut [0; 104]));
        assert!(info(id, &[], &mut [0; 112]));
        assert!(!equal(id, &bytes(&[u64::MAX]), &mut []));
        assert!(equal(id, &bytes(&[id]), &mut []));
        assert!(!size(0, &bytes(&[0, 0, 9]), &mut [0; 16]));
        assert!(!crop(0, &bytes(&[0; 8]), &mut [0; 32]));
    }
}
