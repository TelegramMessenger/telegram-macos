use std::sync::atomic::{AtomicUsize, Ordering};
use telegram_subject_cutout::{Photo, Refusal};

const SIDE: usize = 120;

fn disc() -> Vec<u8> {
    let color = |place: usize| {
        let (x, y) = ((place % SIDE) as i32 - 60, (place / SIDE) as i32 - 60);
        if x * x + y * y < 900 { [220, 40, 30, 255] } else { [40, 90, 200, 255] }
    };
    (0..SIDE * SIDE).flat_map(color).collect()
}

fn photo(pixels: &[u8]) -> Photo<'_> {
    Photo::new(pixels, SIDE, SIDE, SIDE * 4, false).expect("a photo")
}

#[test]
fn a_disc_is_cut_out_of_its_ground() {
    let pixels = disc();
    let photo = photo(&pixels);
    let found = photo.subjects(None, || false).expect("an answer").expect("a disc");
    assert_eq!((found.width(), found.height(), found.labels().len()), (SIDE, SIDE, SIDE * SIDE));
    assert_eq!((found.labels()[60 * SIDE + 60], found.labels()[0]), (1, 0));
    let picture = found.cut(&photo, |label| label == 1, || false).expect("a picture");
    let pixel = |x: usize, y: usize| &picture[(y * SIDE + x) * 4..][..4];
    assert_eq!((pixel(60, 60), pixel(0, 0)), (&[30, 40, 220, 255][..], &[0; 4][..]));
    assert!(found.cut(&photo, |_| false, || false).expect("a picture").iter().all(|&byte| byte == 0));
}

#[test]
fn a_figure_on_a_transparent_ground_is_cut_out_whole() {
    for color in [[220, 40, 30, 255], [0, 0, 0, 255]] {
        let is_figure = |place: usize| {
            let (x, y) = ((place % SIDE) as i32 - 60, (place / SIDE) as i32);
            x * x + (y - 48) * (y - 48) < 576 || y >= 66 && x.abs() < 36
        };
        let pixels: Vec<u8> =
            (0..SIDE * SIDE).flat_map(|place| if is_figure(place) { color } else { [0; 4] }).collect();
        let photo = photo(&pixels);
        let found = photo.subjects(None, || false).expect("an answer").expect("a figure");
        let picture = found.cut(&photo, |_| true, || false).expect("a picture");
        let kept = picture.as_chunks::<4>().0.iter().map(|pixel| pixel[3] == 255);
        assert_eq!(
            (0..SIDE * SIDE).zip(kept).filter(|&(place, kept)| is_figure(place) != kept).count(),
            0,
            "{color:?}"
        );
    }
}

#[test]
fn a_layout_that_the_bytes_do_not_have_is_refused() {
    let pixels = disc();
    let refused = |width, height, row_bytes| Photo::new(&pixels, width, height, row_bytes, true).err();
    for (width, height, row_bytes) in [
        (0, SIDE, SIDE * 4),
        (SIDE, 0, SIDE * 4),
        (SIDE, SIDE, SIDE * 4 - 1),
        (SIDE, SIDE + 1, SIDE * 4),
        (SIDE, SIDE, SIDE * 4 + 1),
        (8193, 1, 8193 * 4),
        (1, 8193, 4),
        (SIDE, SIDE, usize::MAX),
        (usize::MAX, usize::MAX, usize::MAX),
        (SIDE, 1, 256 * 1024 * 1024 + 1),
    ] {
        assert_eq!(refused(width, height, row_bytes), Some(Refusal::Layout), "{width} {height} {row_bytes}");
    }
    let found = photo(&pixels).subjects(None, || false).expect("an answer").expect("a disc");
    let other = Photo::new(&pixels, SIDE, SIDE - 1, SIDE * 4, false).expect("a photo");
    assert_eq!(found.cut(&other, |_| true, || false), Err(Refusal::Layout));
}

#[test]
fn a_photo_without_a_subject_has_no_answer() {
    let pixels = vec![120; SIDE * SIDE * 4];
    assert!(photo(&pixels).subjects(None, || false).expect("an answer").is_none());
    assert!(photo(&pixels).subjects(Some((0.5, 0.5)), || false).expect("an answer").is_none());
    assert!(photo(&vec![0; SIDE * SIDE * 4]).subjects(None, || false).expect("an answer").is_none());
    for (width, height) in [(1, 1), (15, 400), (400, 15), (8192, 1), (1, 8192)] {
        let pixels = vec![90; width * height * 4];
        let photo = Photo::new(&pixels, width, height, width * 4, false).expect("a photo");
        assert!(photo.subjects(Some((0.0, 1.0)), || false).expect("an answer").is_none());
    }
}

#[test]
fn a_point_outside_the_photo_is_no_point() {
    let pixels = disc();
    let labels = |point| {
        let found = photo(&pixels).subjects(point, || false).expect("an answer").expect("a disc");
        found.labels().to_vec()
    };
    let usual = labels(None);
    for point in [(f64::NAN, 0.5), (0.5, f64::INFINITY), (-0.1, 0.5), (0.5, 1.1)] {
        assert_eq!(labels(Some(point)), usual);
    }
}

#[test]
fn every_click_in_a_photo_answers_like_a_new_search() {
    let pixels = disc();
    let photo = photo(&pixels);
    let search = photo.search(|| false).expect("an answer").expect("a search");
    let labels = |found: Option<telegram_subject_cutout::Subjects>| found.map(|found| found.labels().to_vec());
    for point in
        [None, Some((0.5, 0.5)), Some((0.05, 0.05)), Some((0.7, 0.6)), Some((2.0, 0.5)), Some((0.5, 0.5)), None]
    {
        let clicked = search.subjects(point, || false).expect("an answer");
        assert_eq!(labels(clicked), labels(photo.subjects(point, || false).expect("an answer")), "{point:?}");
    }
    assert!(matches!(search.subjects(Some((0.05, 0.05)), || true), Err(Refusal::Cancelled)));
    let found = search.subjects(Some((0.5, 0.5)), || true).expect("an answer").expect("a disc");
    drop(search);
    assert!(found.cut(&photo, |_| true, || false).is_ok());
    assert!(matches!(photo.search(|| true), Err(Refusal::Cancelled)));
    assert!(
        Photo::new(&pixels, 15, SIDE, SIDE * 4, false).expect("a photo").search(|| false).expect("an answer").is_none()
    );
}

#[test]
fn work_that_is_no_longer_wanted_stops() {
    let pixels = disc();
    let photo = photo(&pixels);
    let checks = AtomicUsize::new(0);
    let found = photo.subjects(Some((0.05, 0.05)), || {
        checks.fetch_add(1, Ordering::Relaxed);
        false
    });
    let found = found.expect("an answer").expect("a disc");
    let last = checks.into_inner();
    assert!(last > 3);
    for wanted in [0, 1, 2, 3, last / 2, last - 1] {
        let checks = AtomicUsize::new(0);
        let is_cancelled = || checks.fetch_add(1, Ordering::Relaxed) >= wanted;
        assert!(matches!(photo.subjects(Some((0.05, 0.05)), is_cancelled), Err(Refusal::Cancelled)), "{wanted}");
    }
    assert_eq!(found.cut(&photo, |_| true, || true), Err(Refusal::Cancelled));
}

fn wrong_pixels_of_a_disc_on_a_card(point: Option<(f64, f64)>) -> usize {
    const CARD: usize = 240;
    let is_disc = |place: usize| {
        let (x, y) = ((place % CARD) as i32 - 120, (place / CARD) as i32 - 120);
        x * x + y * y < 2025
    };
    let color = |place: usize| {
        let (x, y) = (place % CARD, place / CARD);
        let is_card = (2..CARD - 2).contains(&x) && (2..CARD - 2).contains(&y);
        match is_card {
            false => [0; 4],
            true if is_disc(place) => [220, 40, 30, 255],
            true => [40 + (y / 12) as u8, 90 + (x / 12) as u8, 200, 255],
        }
    };
    let pixels: Vec<u8> = (0..CARD * CARD).flat_map(color).collect();
    let photo = Photo::new(&pixels, CARD, CARD, CARD * 4, false).expect("a photo");
    let found = photo.subjects(point, || false).expect("an answer").expect("a disc");
    let picture = found.cut(&photo, |_| true, || false).expect("a picture");
    let kept = picture.as_chunks::<4>().0.iter().map(|pixel| pixel[3] > 0);
    (0..CARD * CARD).zip(kept).filter(|&(place, kept)| is_disc(place) != kept).count()
}

#[test]
fn a_disc_on_a_card_inside_a_clear_margin_is_found_without_a_point() {
    assert_eq!(wrong_pixels_of_a_disc_on_a_card(None), 0);
}

#[test]
fn a_disc_on_a_card_inside_a_clear_margin_is_cut_without_the_ground_of_the_card() {
    assert_eq!(wrong_pixels_of_a_disc_on_a_card(Some((0.5, 0.5))), 0);
}
