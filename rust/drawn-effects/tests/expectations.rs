use telegram_drawn_effects::{Canvas, Caption, Dust, Grains, Image, Picture, STATES, Track, draw_grains, draw_track};

const REST: [f32; 4] = [0.0; 4];
const WORN: [f32; 4] = [100.0, 2.0, 0.5, 0.0];
const STILL: [f32; 4] = [100.0, 2.0, 0.5, 1.0];

fn draw(state: [f32; 4], grown: &[(usize, usize, f32)], scale: f32, time: f32, caption: Option<Caption>) -> Image {
    let mut states = vec![[0.0, -100.0, 0.0, 0.0]; STATES];
    states[0] = state;
    for (start, end, time) in grown {
        states[122 + start..122 + end].fill([*time, 1.0, 0.0, 0.0]);
    }
    let canvas = Canvas { width: 200.0, height: 88.0, scale };
    draw_track(&Track { states: &states, color: [0.2, 0.4, 0.6], canvas, time, caption }).expect("a track")
}

fn pixel(image: &Image, x: usize, y: usize) -> &[u8] {
    &image.pixels[(y * image.width + x) * 4..][..4]
}

fn check(found: &[u8], expected: &[u8], limit: u8) {
    let is_near = found.len() == expected.len() && found.iter().zip(expected).all(|(a, b)| a.abs_diff(*b) <= limit);
    assert!(is_near, "{found:?} instead of {expected:?}");
}

fn alphas(image: &Image, places: &[(usize, usize)]) -> Vec<u8> {
    places.iter().map(|(x, y)| pixel(image, *x, *y)[3]).collect()
}

#[test]
fn the_track_has_round_ends_and_wears_away_behind_the_thumb() {
    let rest = draw(REST, &[], 1.0, 0.0, None);
    check(pixel(&rest, 100, 44), &[153, 102, 51, 255], 1);
    let places = [(100, 23), (100, 64), (0, 24), (14, 24), (15, 24), (12, 25), (8, 27)];
    check(&alphas(&rest, &places), &[0, 0, 0, 37, 123, 142, 85], 1);
    let worn = draw(WORN, &[], 1.0, 0.0, None);
    let edges = (24..64).map(|row| (0..200).find(|x| pixel(&worn, *x, row)[3] > 127).unwrap_or(0) as u8);
    let expected = [
        97, 98, 100, 100, 102, 102, 104, 104, 104, 103, 103, 102, 101, 102, 102, 102, 101, 101, 101, 98, 98, 97, 100,
        103, 104, 102, 101, 99, 100, 101, 102, 102, 101, 102, 102, 103, 103, 103, 100, 100,
    ];
    check(&edges.collect::<Vec<_>>(), &expected, 1);
    let still = draw(STILL, &[], 1.0, 0.0, None);
    for row in [30, 44, 58] {
        check(&alphas(&still, &[(98, row), (99, row), (100, row), (101, row)]), &[0, 14, 241, 255], 1);
    }
    let sharp = draw(STILL, &[], 2.0, 0.0, None);
    assert_eq!((sharp.width, sharp.height), (400, 176));
    check(&alphas(&sharp, &[(198, 88), (199, 88), (200, 88), (201, 88)]), &[0, 62, 193, 255], 1);
}

#[test]
fn the_track_grows_back_strip_by_strip() {
    let grown = [(60, 90, 1.72), (90, 120, 1.9)];
    let track = draw([50.0, 2.0, 0.25, 0.0], &grown, 1.0, 0.0, None);
    for (row, shown) in [(44, [255, 149, 137, 139, 0]), (47, [255, 140, 55, 97, 0]), (48, [255, 83, 61, 84, 0])] {
        check(&alphas(&track, &[80, 102, 120, 140, 160].map(|x| (x, row))), &shown, 4);
    }
    let still = draw([50.0, 2.0, 0.25, 1.0], &grown, 1.0, 0.0, None);
    check(&alphas(&still, &[(120, 44), (160, 44)]), &[255, 255], 1);
}

#[test]
fn the_caption_shimmers_and_goes_with_the_track() {
    let letters =
        (0..8000).map(|place| if place < 4000 && place / 4 % 100 != 11 { 255 } else { 0 }).collect::<Vec<_>>();
    let picture = Picture::new(100, 20, &letters).expect("a caption");
    let caption = Caption { picture, left: 50.0, bottom: 14.0, width: 100.0, height: 20.0 };
    let blue = |state: [f32; 4], time: f32, points: &[(usize, usize)]| {
        let track = draw(state, &[], 1.0, time, Some(caption));
        points.iter().map(|(x, y)| pixel(&track, *x, *y)[0]).collect::<Vec<_>>()
    };
    let points = [(60, 35), (61, 35), (100, 35), (140, 35), (100, 45), (49, 35)];
    check(&blue(REST, 0.4, &points), &[211, 153, 189, 189, 153, 153], 1);
    check(&blue(REST, 0.8, &points), &[189, 153, 254, 189, 153, 153], 1);
    check(&blue([0.0, 0.0, 0.0, 1.0], 0.8, &points), &[255, 153, 255, 255, 153, 153], 1);
    check(&blue(STILL, 0.8, &[(60, 35), (99, 35), (101, 35)]), &[0, 22, 255], 1);
}

#[test]
fn grains_lie_over_each_other_and_fade_at_the_border() {
    let grains = |list: &[[f32; 4]], background: f32| -> Option<Grains> {
        let grains = list.iter().map(|[x, y, alpha, shade]| [*x, *y, 3.0, *alpha, *shade, 0.0, 0.0, 0.0]);
        let canvas = Canvas { width: 100.0, height: 80.0, scale: 1.0 };
        draw_grains(&Dust { grains: &grains.collect::<Vec<_>>(), background, canvas, origin: [10.0, 20.0] })
    };
    let pair = grains(&[[40.0, 20.0, 0.8, 0.5], [42.0, 20.0, 0.5, 1.0]], 0.9).expect("two grains");
    assert!(pair.left <= 47 && pair.left + pair.image.width >= 55 && pair.image.width < 12);
    assert!(pair.top <= 37 && pair.top + pair.image.height >= 43 && pair.image.height < 10);
    let at = |x: usize, y: usize| pixel(&pair.image, x - pair.left, y - pair.top);
    let row = (48..54).flat_map(|x| at(x, 40)[2..].to_vec()).collect::<Vec<_>>();
    check(&row, &[127, 179, 142, 206, 138, 225, 130, 217, 77, 142, 58, 112], 1);
    check(&(38..43).map(|y| at(50, y)[3]).collect::<Vec<_>>(), &[195, 225, 225, 197, 33], 1);
    for (x, y, shown) in [(0.0, 20.0, 84), (-4.0, 20.0, 31), (40.0, -10.0, 45), (40.0, 30.0, 159), (84.0, 20.0, 31)] {
        let alone = grains(&[[x, y, 0.8, 0.5]], 0.9).expect("a grain");
        let (across, down) = (x as isize + 10, 60 - y as isize);
        assert!((alone.left as isize..(alone.left + alone.image.width) as isize).contains(&across));
        assert!((alone.top as isize..(alone.top + alone.image.height) as isize).contains(&down));
        let most = alone.image.pixels.iter().skip(3).step_by(4).max().copied();
        check(most.as_slice(), &[shown], 1);
    }
    let dark = grains(&[[40.0, 20.0, 1.0, 0.5]], 0.2).expect("a grain");
    check(dark.image.pixels.iter().max().copied().as_slice(), &[252], 1);
    assert!(grains(&[], 0.9).is_none());
    assert!(grains(&[[-10.0, 20.0, 1.0, 1.0], [40.0, 20.0, 0.0, 1.0]], 0.9).is_none());
}
