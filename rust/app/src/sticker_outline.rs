use loom_bridge::{LoomBridgeAnswer, border, bytes};
use telegram_sticker_outline::trace;

border! {
    answer telegram_sticker_outline_trace = trace_outline;
}

pub fn trace_outline(side: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let side = usize::try_from(side).ok()?;
        let points = trace(input, side)?;
        let mut out = Vec::with_capacity(points.len().checked_mul(16)?);
        for point in points {
            out.extend_from_slice(&point.x.to_le_bytes());
            out.extend_from_slice(&point.y.to_le_bytes());
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn sticker_outline_border_traces_square() {
        let mut rgba = vec![0u8; 8 * 8 * 4];
        for y in 0..2 {
            for x in 2..6 {
                rgba[4 * (y * 8 + x) + 3] = 255;
            }
        }
        let id = answer_id(trace_outline(8, &rgba)).unwrap();
        let data = find::<Vec<u8>>(id).unwrap();
        assert_eq!(data.len(), 4 * 16);
        assert!(answer_id(trace_outline(0, &[])).is_none());
    }
}
