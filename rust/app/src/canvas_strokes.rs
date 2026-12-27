use loom_bridge::border;
use telegram_canvas_strokes::{Point, arrow_head_by, marker_stamps_each};

border! {
    fill telegram_canvas_strokes_arrow_head = arrow_head;
    fill telegram_canvas_strokes_marker_stamps = marker_stamps;
}

fn read_f64(chunk: &[u8]) -> f64 {
    f64::from_ne_bytes([
        chunk[0], chunk[1], chunk[2], chunk[3], chunk[4], chunk[5], chunk[6], chunk[7],
    ])
}

fn decode_points(raw: &[u8]) -> Option<Vec<Point>> {
    let (chunks, []) = raw.as_chunks::<16>() else {
        return None;
    };
    let mut points = Vec::with_capacity(chunks.len());
    for chunk in chunks {
        points.push([read_f64(&chunk[0..8]), read_f64(&chunk[8..16])]);
    }
    Some(points)
}

pub fn arrow_head(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if input.len() < 24 || output.len() != 48 {
        return false;
    }
    let line_width = read_f64(&input[0..8]);
    let canvas_width = read_f64(&input[8..16]);
    let canvas_height = read_f64(&input[16..24]);
    let (chunks, []) = input[24..].as_chunks::<16>() else {
        return false;
    };
    let point = |i: usize| [read_f64(&chunks[i][..8]), read_f64(&chunks[i][8..])];
    let Some([a, b, c]) =
        arrow_head_by(chunks.len(), point, line_width, canvas_width, canvas_height)
    else {
        return false;
    };
    for (dst, value) in output
        .chunks_exact_mut(8)
        .zip([a[0], a[1], b[0], b[1], c[0], c[1]])
    {
        dst.copy_from_slice(&value.to_ne_bytes());
    }
    true
}

pub fn marker_stamps(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() < 8 {
        return false;
    }
    let Some(points) = decode_points(input) else {
        return false;
    };
    let (header, rest) = output.split_at_mut(8);
    let capacity = rest.len() / 16;
    let mut count: usize = 0;
    marker_stamps_each(&points, f64::from_bits(id), |[x, y]| {
        if count < capacity {
            let base = count * 16;
            rest[base..base + 8].copy_from_slice(&x.to_ne_bytes());
            rest[base + 8..base + 16].copy_from_slice(&y.to_ne_bytes());
        }
        count += 1;
    });
    let Ok(total) = u64::try_from(count) else {
        return false;
    };
    header.copy_from_slice(&total.to_ne_bytes());
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn arrow_and_marker_border_work_and_validate() {
        let mut arrow_in = Vec::new();
        for v in [2.0f64, 200.0, 100.0, 0.0, 0.0, 50.0, 0.0, 100.0, 0.0] {
            arrow_in.extend_from_slice(&v.to_ne_bytes());
        }
        let mut out = [0u8; 48];
        assert!(arrow_head(0, &arrow_in, &mut out));
        assert_eq!(read_f64(&out[16..24]), 100.0);
        assert_eq!(read_f64(&out[24..32]), 0.0);
        assert!(!arrow_head(0, &arrow_in[..16], &mut out));
        arrow_in.push(1);
        assert!(!arrow_head(0, &arrow_in, &mut out));
        arrow_in.pop();
        assert!(!arrow_head(0, &arrow_in, &mut out[..40]));

        let mut pts = Vec::new();
        for v in [0.0f64, 0.0, 10.0, 10.0, 20.0, 0.0] {
            pts.extend_from_slice(&v.to_ne_bytes());
        }
        let mut tiny = [0u8; 8];
        assert!(marker_stamps(160.0f64.to_bits(), &pts, &mut tiny));
        assert_eq!(u64::from_ne_bytes(tiny), 3);
        let mut raw = [0u8; 8 + 3 * 16];
        assert!(marker_stamps(160.0f64.to_bits(), &pts, &mut raw));
        assert_eq!(read_f64(&raw[24..32]), 8.75);
        assert_eq!(read_f64(&raw[32..40]), 6.25);
        assert!(!marker_stamps(16.0f64.to_bits(), &[0u8; 8], &mut raw));
        assert!(!marker_stamps(16.0f64.to_bits(), &pts, &mut raw[..4]));
    }
}
