use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_sticker_colors::key_paths::{KeyPathColor, paint_key_paths};
use telegram_sticker_colors::{Options, prepare_lottie_input};

fn take_u64(input: &[u8], offset: usize) -> Option<u64> {
    Some(u64::from_ne_bytes(
        input.get(offset..offset + 8)?.try_into().ok()?,
    ))
}

fn take_f64(input: &[u8], offset: usize) -> Option<f64> {
    Some(f64::from_ne_bytes(
        input.get(offset..offset + 8)?.try_into().ok()?,
    ))
}

pub(crate) fn open(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if input.len() != 48 {
                return None;
            }
            let flags = take_u64(input, 0)?;
            if flags & !3 != 0 {
                return None;
            }
            let maximum_output_size = usize::try_from(take_u64(input, 8)?).ok()?;
            let fitz_modifier = if flags & 1 != 0 {
                Some(i32::try_from(take_u64(input, 16)? as i64).ok()?)
            } else {
                None
            };
            let color = if flags & 2 != 0 {
                Some([
                    take_f64(input, 24)?,
                    take_f64(input, 32)?,
                    take_f64(input, 40)?,
                ])
            } else {
                None
            };
            Some(Options {
                fitz_modifier,
                color,
                maximum_output_size,
            })
        },
    )
}

pub(crate) fn prepare(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let options = *find::<Options>(id)?;
        let output = prepare_lottie_input(input, options, |_, _| None)?;
        Some(output.into_bytes())
    })
}

pub(crate) fn key_paths(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let count = usize::try_from(take_u64(input, 0)?).ok()?;
        let mut rest = input.get(8..)?;
        let mut colors = Vec::new();
        for _ in 0..count {
            let rgb = [take_f64(rest, 0)?, take_f64(rest, 8)?, take_f64(rest, 16)?];
            let length = usize::try_from(take_u64(rest, 24)?).ok()?;
            let (path, after) = rest.get(32..)?.split_at_checked(length)?;
            colors.push(KeyPathColor {
                key_path: std::str::from_utf8(path).ok()?,
                rgb,
            });
            rest = after;
        }
        paint_key_paths(rest, &colors)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn config(flags: u64, limit: u64, fitz: i64, rgb: [f64; 3]) -> Vec<u8> {
        let mut out = Vec::with_capacity(48);
        out.extend_from_slice(&flags.to_ne_bytes());
        out.extend_from_slice(&limit.to_ne_bytes());
        out.extend_from_slice(&(fitz as u64).to_ne_bytes());
        for value in rgb {
            out.extend_from_slice(&value.to_ne_bytes());
        }
        out
    }

    #[test]
    fn recolor_and_fitz_through_border() {
        let handle = id(open(0, &config(2, 1024, 0, [0.1, 0.2, 0.3]))).unwrap();
        let out_id = id(prepare(handle, br#"{"k": [1, 0, 0.5, 1]}"#)).unwrap();
        let out = find::<Vec<u8>>(out_id).unwrap();
        assert_eq!(out.as_slice(), br#"{"k":[0.1,0.2,0.3,1]}"#);

        let fitz_handle = id(open(0, &config(1, 1024, 4, [0.0; 3]))).unwrap();
        let empty_id = id(prepare(fitz_handle, b"\xef\xbb\xbf")).unwrap();
        assert!(find::<Vec<u8>>(empty_id).unwrap().is_empty());
    }

    #[test]
    fn paints_by_key_path_and_refuses_broken_input() {
        let file = br#"{"layers":[{"ty":4,"nm":"a","shapes":[{"ty":"fl","nm":"one","c":{"a":0,"k":[0,0,0,1]}}]}]}"#;
        let mut input = 1u64.to_ne_bytes().to_vec();
        for value in [1.0f64, 0.0, 0.0] {
            input.extend_from_slice(&value.to_ne_bytes());
        }
        input.extend_from_slice(&5u64.to_ne_bytes());
        input.extend_from_slice(b"a.one");
        input.extend_from_slice(file);
        let painted = find::<Vec<u8>>(id(key_paths(0, &input)).unwrap()).unwrap();
        assert!(
            painted
                .windows(18)
                .any(|part| part == br#"[1.0,0.0,0.0,1]}}]"#)
        );
        assert!(id(key_paths(0, &input[..20])).is_none());
        assert!(id(key_paths(0, &u64::MAX.to_ne_bytes())).is_none());
    }

    #[test]
    fn rejects_bad_config_and_limits() {
        assert!(id(open(0, &[0; 47])).is_none());
        assert!(id(open(0, &config(4, 1024, 0, [0.0; 3]))).is_none());
        let handle = id(open(0, &config(2, 5, 0, [0.1, 0.2, 0.3]))).unwrap();
        assert!(id(prepare(handle, br#"{"k":[0,0,0,1]}"#)).is_none());
        assert!(id(prepare(handle, &[0xff])).is_none());
    }
}
