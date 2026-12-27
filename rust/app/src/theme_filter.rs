use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_theme_filter::ContentFilter;

struct FilterRequest {
    filter: ContentFilter,
    width: usize,
    height: usize,
    bytes_per_row: usize,
}

fn u64s<const N: usize>(input: &[u8]) -> Option<[u64; N]> {
    if input.len() != N * 8 {
        return None;
    }
    let chunks = input.as_chunks::<8>().0;
    Some(std::array::from_fn(|i| u64::from_le_bytes(chunks[i])))
}

fn open(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if id != 0 {
                return None;
            }
            let [saturation, has_tint, tint, width, height, bytes_per_row] = u64s::<6>(input)?;
            let tint = if has_tint != 0 {
                Some(u32::try_from(tint).ok()?)
            } else {
                None
            };
            let width = usize::try_from(width).ok()?;
            let height = usize::try_from(height).ok()?;
            let bytes_per_row = usize::try_from(bytes_per_row).ok()?;
            let filter = ContentFilter::new(f64::from_bits(saturation), tint);
            Some(FilterRequest {
                filter,
                width,
                height,
                bytes_per_row,
            })
        },
    )
}

fn apply_bgra(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() != output.len() {
        return false;
    }
    let Some(req) = find::<FilterRequest>(id) else {
        return false;
    };
    output.copy_from_slice(input);
    req.filter
        .apply_bgra(output, req.width, req.height, req.bytes_per_row);
    true
}

loom_bridge::border! {
    answer telegram_theme_filter_open = open;
}

loom_bridge::border! {
    fill telegram_theme_filter_bgra = apply_bgra;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    #[test]
    fn theme_filter_border_validates_and_filters_bgra() {
        assert!(id(open(1, &[0; 48])).is_none());
        assert!(id(open(0, &[0; 40])).is_none());
        let args: Vec<u8> = [0.0f64.to_bits(), 0, 0, 2, 1, 8]
            .into_iter()
            .flat_map(u64::to_le_bytes)
            .collect();
        let req = id(open(0, &args)).unwrap();
        let input = [0u8, 0, 255, 255, 255, 0, 0, 128, 99];
        let mut output = [0u8; 9];
        assert!(apply_bgra(req, &input, &mut output));
        assert_eq!(output, [76, 76, 76, 255, 29, 29, 29, 128, 99]);
        assert!(!apply_bgra(req, &input, &mut output[..8]));
    }
}
