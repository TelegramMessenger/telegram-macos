use crate::avatar_video::{floats, words, write};
use telegram_photo_editing::{PhotoCut, Rect, Size, Turn};

loom_bridge::border! {
    fill telegram_photo_cut = cut;
    fill telegram_photo_cut_crop = crop;
}

fn cut(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([width, height, turn, mirrored, cropped, x, y, w, h]) = words(input) else {
        return false;
    };
    let turn = match turn {
        0 => None,
        1 => Some(Turn::Right),
        2 => Some(Turn::Down),
        3 => Some(Turn::Left),
        _ => return false,
    };
    if mirrored > 1 || cropped > 1 {
        return false;
    }
    let [x, y, w, h] = [x, y, w, h].map(f64::from_bits);
    let part = (cropped == 1).then_some(Rect::new(x, y, w, h));
    let [width, height] = [width, height].map(u64::cast_signed);
    let Some(cut) = PhotoCut::new(width, height, turn, mirrored == 1, part) else {
        return false;
    };
    let (full, t, frame) = (cut.full_size(), cut.transform(), cut.frame());
    write(
        output,
        [
            cut.columns.cast_unsigned(),
            cut.rows.cast_unsigned(),
            full.width.to_bits(),
            full.height.to_bits(),
            t.m11.to_bits(),
            t.m12.to_bits(),
            t.m21.to_bits(),
            t.m22.to_bits(),
            t.tx.to_bits(),
            t.ty.to_bits(),
            frame.x.to_bits(),
            frame.y.to_bits(),
            frame.width.to_bits(),
            frame.height.to_bits(),
        ],
    )
}

fn crop(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some([x, y, w, h, from_width, from_height, to_width, to_height]) = floats(input) else {
        return false;
    };
    let Some(part) = PhotoCut::crop(
        Rect::new(x, y, w, h),
        Size::new(from_width, from_height),
        Size::new(to_width, to_height),
    ) else {
        return false;
    };
    write(
        output,
        [part.x, part.y, part.width, part.height].map(f64::to_bits),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    #[test]
    fn bad_sizes_lengths_and_marks_are_refused() {
        let good = [3, 2, 1, 1, 0, 0, 0, 0, 0];
        let mut out = [0; 112];
        assert!(cut(0, &bytes(&good), &mut out));
        assert_eq!(words::<14>(&out).unwrap()[..2], [2, 3]);
        assert!(!cut(0, &[], &mut out));
        assert!(!cut(0, &bytes(&good)[1..], &mut out));
        assert!(!cut(0, &bytes(&good), &mut out[8..]));
        for (at, bad) in [
            (0, 0),
            (0, u64::MAX),
            (1, 1 << 62),
            (2, 4),
            (3, 2),
            (4, 1),
            (4, 2),
        ] {
            let mut input = good;
            input[at] = bad;
            assert!(!cut(0, &bytes(&input), &mut out), "{at} {bad}");
        }
        assert!(!crop(0, &bytes(&[0; 8]), &mut [0; 32]));
        let selection = [0.0, 0.0, 1.0, 1.0, 2.0, 2.0, 4.0, 4.0].map(f64::to_bits);
        assert!(crop(0, &bytes(&selection), &mut [0; 32]));
        assert!(!crop(0, &bytes(&selection), &mut [0; 24]));
        assert!(!crop(0, &bytes(&selection[1..]), &mut [0; 32]));
    }
}
