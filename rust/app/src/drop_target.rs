use loom_bridge::border;
use telegram_drop_target::{Rect, Row, landing};

border! {
    fill telegram_drop_target_landing = fill_landing;
}

const MAX_ROWS: usize = 4_096;
const MAX_PARTS_PER_ROW: usize = 1_024;

fn read_f64(bytes: &[u8], index: usize) -> Option<f64> {
    let start = index.checked_mul(8)?;
    let chunk: [u8; 8] = bytes.get(start..start.checked_add(8)?)?.try_into().ok()?;
    Some(f64::from_le_bytes(chunk))
}

fn read_rect(bytes: &[u8], index: usize) -> Option<Rect> {
    Some(Rect {
        x: read_f64(bytes, index)?,
        y: read_f64(bytes, index + 1)?,
        width: read_f64(bytes, index + 2)?,
        height: read_f64(bytes, index + 3)?,
    })
}

fn read_count(bytes: &[u8], index: usize, limit: usize) -> Option<usize> {
    let value = read_f64(bytes, index)?;
    if !value.is_finite() || value < 0.0 || value > limit as f64 {
        return None;
    }
    let count = value as usize;
    if count as f64 != value {
        return None;
    }
    Some(count)
}

fn write_f64(bytes: &mut [u8], index: usize, value: f64) -> Option<()> {
    let start = index.checked_mul(8)?;
    let chunk = bytes.get_mut(start..start.checked_add(8)?)?;
    chunk.copy_from_slice(&value.to_le_bytes());
    Some(())
}

pub fn fill_landing(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() < 72 || input.len() % 8 != 0 {
        return false;
    }
    let Some(bounds) = read_rect(input, 0) else {
        return false;
    };
    let (Some(px), Some(py), Some(horiz), Some(hov), Some(row_count)) = (
        read_f64(input, 4),
        read_f64(input, 5),
        read_f64(input, 6),
        read_f64(input, 7),
        read_count(input, 8, MAX_ROWS),
    ) else {
        return false;
    };
    let hovered = if hov < 0.0 {
        None
    } else if hov.is_finite() && hov <= MAX_ROWS as f64 && (hov as usize) as f64 == hov {
        Some(hov as usize)
    } else {
        return false;
    };
    let Some(expected_out) = row_count.checked_mul(48) else {
        return false;
    };
    if output.len() != expected_out {
        return false;
    }
    let mut cursor = 9usize;
    let mut rows = Vec::with_capacity(row_count);
    for _ in 0..row_count {
        let Some(frame) = read_rect(input, cursor) else {
            return false;
        };
        let Some(part_count) = read_count(input, cursor + 4, MAX_PARTS_PER_ROW) else {
            return false;
        };
        cursor += 5;
        let mut parts = Vec::with_capacity(part_count);
        for _ in 0..part_count {
            let Some(part) = read_rect(input, cursor) else {
                return false;
            };
            parts.push(part);
            cursor += 4;
        }
        rows.push(Row { frame, parts });
    }
    if cursor * 8 != input.len() {
        return false;
    }
    let Some(result) = landing(&rows, bounds, (px, py), horiz != 0.0, hovered) else {
        return false;
    };
    if result.scales.len() != row_count
        || result.offsets.len() != row_count
        || result.backdrops.len() != row_count
    {
        return false;
    }
    for i in 0..row_count {
        let base = i * 6;
        let b = result.backdrops[i];
        if write_f64(output, base, result.scales[i]).is_none()
            || write_f64(output, base + 1, result.offsets[i]).is_none()
            || write_f64(output, base + 2, b.x).is_none()
            || write_f64(output, base + 3, b.y).is_none()
            || write_f64(output, base + 4, b.width).is_none()
            || write_f64(output, base + 5, b.height).is_none()
        {
            return false;
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn landing_roundtrip_matches_crate() {
        let rows = vec![
            Row {
                frame: Rect { x: 0.0, y: 0.0, width: 72.0, height: 60.0 },
                parts: vec![
                    Rect { x: 20.0, y: 10.0, width: 32.0, height: 32.0 },
                    Rect { x: 16.0, y: 44.0, width: 40.0, height: 12.0 },
                ],
            },
            Row {
                frame: Rect { x: 0.0, y: 60.0, width: 72.0, height: 60.0 },
                parts: vec![
                    Rect { x: 20.0, y: 70.0, width: 32.0, height: 32.0 },
                    Rect { x: 16.0, y: 104.0, width: 40.0, height: 12.0 },
                ],
            },
        ];
        let bounds = Rect { x: 0.0, y: 0.0, width: 72.0, height: 300.0 };
        let expected = landing(&rows, bounds, (36.0, 30.0), false, Some(0)).unwrap();

        let mut floats: Vec<f64> = vec![
            bounds.x, bounds.y, bounds.width, bounds.height,
            36.0, 30.0, 0.0, 0.0, rows.len() as f64,
        ];
        for r in &rows {
            floats.extend([r.frame.x, r.frame.y, r.frame.width, r.frame.height, r.parts.len() as f64]);
            for p in &r.parts {
                floats.extend([p.x, p.y, p.width, p.height]);
            }
        }
        let input: Vec<u8> = floats.iter().flat_map(|v| v.to_le_bytes()).collect();
        let mut output = vec![0u8; rows.len() * 48];
        assert!(fill_landing(0, &input, &mut output));
        for i in 0..rows.len() {
            assert_eq!(read_f64(&output, i * 6).unwrap().to_bits(), expected.scales[i].to_bits());
            assert_eq!(read_f64(&output, i * 6 + 1).unwrap().to_bits(), expected.offsets[i].to_bits());
            assert_eq!(read_f64(&output, i * 6 + 2).unwrap().to_bits(), expected.backdrops[i].x.to_bits());
            assert_eq!(read_f64(&output, i * 6 + 3).unwrap().to_bits(), expected.backdrops[i].y.to_bits());
            assert_eq!(read_f64(&output, i * 6 + 4).unwrap().to_bits(), expected.backdrops[i].width.to_bits());
            assert_eq!(read_f64(&output, i * 6 + 5).unwrap().to_bits(), expected.backdrops[i].height.to_bits());
        }
        assert!(!fill_landing(0, &input[..8], &mut output));
    }
}
