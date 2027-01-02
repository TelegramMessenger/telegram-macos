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

struct Scene {
    size: (usize, usize),
    pixels: Vec<u8>,
}

impl Scene {
    fn new(width: usize, height: usize, color: impl Fn(i32, i32) -> [i32; 3]) -> Self {
        let pixel = |place: usize| {
            let color = color((place % width) as i32, (place / width) as i32);
            [color[0] as u8, color[1] as u8, color[2] as u8, 255]
        };
        Self { size: (width, height), pixels: (0..width * height).flat_map(pixel).collect() }
    }

    fn cut(&self, point: Option<(f64, f64)>) -> Option<Vec<u8>> {
        let (width, height) = self.size;
        let photo = Photo::new(&self.pixels, width, height, width * 4, false).expect("a photo");
        let found = photo.subjects(point, || false).expect("an answer")?;
        Some(found.cut(&photo, |_| true, || false).expect("a picture"))
    }
}

fn meadow(x: i32, y: i32) -> [i32; 3] {
    [60 + y / 8, 120 + x / 12, 60 + (x * 31 + y * 17) % 9]
}

fn is_inside(x: i32, y: i32, circle: (i32, i32, i32)) -> bool {
    (x - circle.0).pow(2) + (y - circle.1).pow(2) <= circle.2 * circle.2
}

fn columns(picture: &[u8], width: usize) -> std::ops::RangeInclusive<usize> {
    let shown = || (0..picture.len() / 4).filter(|place| picture[place * 4 + 3] > 0).map(|place| place % width);
    shown().min().expect("a subject")..=shown().max().expect("a subject")
}

#[test]
fn a_ball_on_a_meadow_is_cut_along_its_edge() {
    let ball = (75, 50, 23);
    let scene = Scene::new(150, 100, |x, y| if is_inside(x, y, ball) { [210, 60, 40] } else { meadow(x, y) });
    let picture = scene.cut(None).expect("a ball");
    let wrong = (0..150 * 100).filter(|&place| {
        let is_opaque = picture[place * 4 + 3] > 127;
        is_opaque != is_inside((place % 150) as i32, (place / 150) as i32, ball)
    });
    assert!(wrong.count() < 47 * 47 * 3 / 100);
    let bgra: Vec<u8> = scene.pixels.as_chunks::<4>().0.iter().flat_map(|&[r, g, b, a]| [b, g, r, a]).collect();
    let padded: Vec<u8> = scene.pixels.chunks(600).flat_map(|row| row.iter().copied().chain([77; 20])).collect();
    for (pixels, row_bytes, is_bgra) in [(bgra, 600, true), (padded, 620, false)] {
        let photo = Photo::new(&pixels, 150, 100, row_bytes, is_bgra).expect("a photo");
        let found = photo.subjects(None, || false).expect("an answer").expect("a ball");
        assert_eq!(found.cut(&photo, |_| true, || false).expect("a picture"), picture);
    }
}

#[test]
fn a_point_on_the_background_still_gives_the_object() {
    let scene = Scene::new(150, 100, |x, y| match is_inside(x, y, (75, 68, 14)) {
        true => [210, 60, 40],
        false if y < 50 => [120 + y / 2, 170 + y / 3, 235],
        false => meadow(x, y),
    });
    let whole = scene.cut(None).expect("a ball");
    assert!((26..=32).contains(&columns(&whole, 150).count()));
    for point in [(0.2, 0.85), (1.0, 0.0)] {
        assert!(scene.cut(Some(point)).expect("a ball") == whole, "{point:?}");
    }
}

#[test]
fn a_large_picture_is_cut_at_its_own_size() {
    let ball = (450, 100, 60);
    let scene = Scene::new(900, 200, |x, y| if is_inside(x, y, ball) { [210, 60, 40] } else { meadow(x, y) });
    let picture = scene.cut(None).expect("a ball");
    let columns = columns(&picture, 900);
    assert!((113..=129).contains(&columns.clone().count()));
    let mut rows = picture.chunks(900 * 4).map(|row| row.as_chunks::<4>().0.iter().any(|color| color[3] > 0));
    let (top, bottom) = (rows.clone().position(|is_shown| is_shown), rows.rposition(|is_shown| is_shown));
    let (top, bottom) = (top.expect("a top row"), bottom.expect("a bottom row"));
    let alpha = |x: usize, y: usize| picture[(y * 900 + x) * 4 + 3];
    let middle = alpha(columns.start() + columns.clone().count() / 2, top + (bottom + 1 - top) / 2);
    assert_eq!([alpha(*columns.start(), top), middle], [0, 255]);
    let is_possible = |&[b, g, r, a]: &[u8; 4]| b.max(g).max(r) <= a;
    assert!(picture.as_chunks::<4>().0.iter().all(is_possible));
}

#[test]
fn a_picture_without_an_object_gives_nothing() {
    for scene in [
        Scene::new(90, 60, |_, _| [128; 3]),
        Scene::new(120, 80, meadow),
        Scene::new(120, 80, |x, _| [x * 2; 3]),
        Scene::new(8, 400, |x, y| [x * 30, y / 2, 0]),
    ] {
        assert!(scene.cut(None).is_none());
    }
}
