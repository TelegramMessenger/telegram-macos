use telegram_photo_editing::PhotoCut;

pub fn drawn(cut: &PhotoCut, source: &[u8], width: usize, height: usize) -> Option<Vec<u8>> {
    if source.len() != width * height * 4 {
        return None;
    }
    let (back, frame) = (cut.transform().inverted()?, cut.frame());
    let mut out = Vec::new();
    for row in 0..cut.rows {
        for column in 0..cut.columns {
            let (x, y) = back.transform_point(frame.x + column as f64 + 0.5, frame.y + frame.height - row as f64 - 0.5);
            let (x, y) = (x - 0.5, height as f64 - 0.5 - y);
            assert!(x.trunc() == x && y.trunc() == y);
            assert!((0.0..width as f64).contains(&x) && (0.0..height as f64).contains(&y));
            out.extend_from_slice(&source[(y as usize * width + x as usize) * 4..][..4]);
        }
    }
    Some(out)
}
