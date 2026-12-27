use telegram_qr_reader::{QrPicture, QrPixels, codes_in_rgba};

fn random(state: &mut u64) -> usize {
    *state ^= *state << 13;
    *state ^= *state >> 7;
    *state ^= *state << 17;
    (*state >> 33) as usize
}

fn grays(levels: Vec<QrPicture>) -> Vec<(usize, usize, Vec<u8>)> {
    levels.iter().map(|level| (level.width(), level.height(), level.gray().to_vec())).collect()
}

fn in_pieces(pixels: &[u8], (width, height): (usize, usize), mut size: impl FnMut() -> usize) -> Option<QrPixels> {
    let mut picture = QrPixels::new(width, height)?;
    let mut rest = pixels;
    while !rest.is_empty() {
        let (piece, others) = rest.split_at(size().min(rest.len()));
        assert!(picture.add(piece));
        rest = others;
    }
    Some(picture)
}

#[test]
fn a_picture_in_pieces_is_the_whole_picture() {
    let mut state = 0x9E37_79B9_7F4A_7C15;
    for case in 0..200 {
        let (width, height) = (21 + random(&mut state) % 60, 21 + random(&mut state) % 60);
        let mut pixels = Vec::new();
        for _ in 0..height {
            let row = pixels.len().checked_sub(width * 4).filter(|_| random(&mut state) % 2 == 0);
            match row {
                Some(start) => pixels.extend_from_within(start..),
                None => pixels.extend((0..width * 4).map(|_| random(&mut state) as u8)),
            }
        }
        let largest = [1, 7, width * 4, 4096][case % 4];
        let pieces = in_pieces(&pixels, (width, height), || 1 + random(&mut state) % largest).unwrap();
        let whole = QrPicture::levels_from_rgba(&pixels, width, height);
        assert_eq!(grays(pieces.clone().levels().unwrap()), grays(whole));
        assert_eq!(pieces.codes().unwrap(), codes_in_rgba(&pixels, width, height));
    }
}

#[test]
fn a_reduced_picture_in_pieces_is_the_whole_picture() {
    let size = (8201, 2101);
    let pixels: Vec<u8> = (0..size.0 * size.1 * 4).map(|index| (index / 97 * 31) as u8).collect();
    let pieces = in_pieces(&pixels, size, || 65536).unwrap().levels().unwrap();
    assert_eq!(pieces[0].scale(), 2.0);
    assert_eq!(grays(pieces), grays(QrPicture::levels_from_rgba(&pixels, size.0, size.1)));
}

#[test]
fn a_picture_with_too_few_or_too_many_pixels_is_refused() {
    let count = 30 * 40 * 4;
    let mut short = in_pieces(&vec![9; count - 1], (30, 40), || 1000).unwrap();
    assert!(short.clone().codes().is_none());
    assert!(!short.add(&[9, 9]));
    assert!(short.clone().codes().is_none());
    assert!(short.add(&[9]));
    assert!(!short.add(&[9]));
    assert_eq!(short.codes(), Some(vec![]));
    for (width, height) in [(20, 400), (400, 20), (0, 0), (usize::MAX, 21), (usize::MAX / 4, 2), (21, 1 << 32)] {
        assert!(QrPixels::new(width, height).is_none());
    }
}
