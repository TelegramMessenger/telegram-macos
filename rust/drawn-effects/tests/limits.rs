use telegram_drawn_effects::{
    Canvas, Caption, Dust, LARGEST_TEXTURE, LONGEST_CANVAS, LONGEST_SIDE, Picture, Rain, STATES, Track, draw_grains,
    draw_track, draw_track_into,
};

fn noise(count: usize) -> Vec<u8> {
    let mut state = 88_172_645_463_325_252u64;
    let mut next = || {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state >> 24) as u8
    };
    (0..count).map(|_| next()).collect()
}

fn rain() -> Rain {
    let (symbols, waves) = (noise(64 * 64 * 4), noise(32 * 32 * 4));
    let pictures = Picture::new(64, 64, &symbols).zip(Picture::new(32, 32, &waves));
    pictures.and_then(|(symbols, waves)| Rain::new(symbols, waves)).expect("two textures")
}

fn canvas(width: f32, height: f32) -> Canvas {
    Canvas { width, height, scale: 1.0 }
}

fn track(states: &[[f32; 4]], canvas: Canvas) -> Track<'_> {
    Track { states, color: [1.0, 0.5, 0.25], canvas, time: 0.6, caption: None }
}

#[test]
fn a_picture_has_every_pixel() {
    let bytes = [0; 24];
    assert!(Picture::new(3, 2, &bytes).is_some());
    assert!(Picture::new(2, 3, &bytes).is_some());
    for (width, height, count) in [(3, 2, 23), (3, 2, 20), (2, 2, 24), (0, 6, 0), (6, 0, 0), (usize::MAX, 2, 24)] {
        assert!(Picture::new(width, height, &bytes[..count]).is_none(), "{width} x {height}, {count}");
    }
}

#[test]
fn a_texture_is_a_square_with_a_power_of_two() {
    for (width, height, is_texture) in [(16, 16, true), (1, 1, true), (16, 8, false), (12, 12, false)] {
        let bytes = vec![0; width * height * 4];
        let square = [0; 4];
        let other = Picture::new(1, 1, &square).expect("one pixel");
        let picture = Picture::new(width, height, &bytes).expect("a picture");
        assert_eq!(Rain::new(picture, other).is_some(), is_texture, "{width} x {height}");
        assert_eq!(Rain::new(other, picture).is_some(), is_texture, "{width} x {height}");
    }
    let side = LARGEST_TEXTURE * 2;
    let bytes = vec![0; side * side * 4];
    let one = Picture::new(1, 1, &[0; 4]).expect("one pixel");
    assert!(Rain::new(Picture::new(side, side, &bytes).expect("a picture"), one).is_none());
}

#[test]
fn the_rain_refuses_other_sizes_and_times() {
    let mut rain = rain();
    for (width, height) in [(0, 9), (9, 0), (LONGEST_SIDE + 1, 9), (9, LONGEST_SIDE + 1), (usize::MAX, usize::MAX)] {
        assert!(rain.draw(width, height, 0.0).is_none(), "{width} x {height}");
    }
    for time in [1e9, -1e9, f32::INFINITY, f32::NEG_INFINITY, f32::NAN] {
        assert!(rain.draw(9, 9, time).is_none(), "{time}");
    }
    for (width, height) in [(1, 1), (LONGEST_SIDE, 1), (1, LONGEST_SIDE), (LONGEST_SIDE, 9)] {
        let image = rain.draw(width, height, 1.0).expect("a frame");
        assert_eq!((image.width, image.height, image.pixels.len()), (width, height, width * height * 4));
    }
    for time in [999_999_900.0, -999_999_900.0, -0.0] {
        assert!(rain.draw(9, 9, time).is_some(), "{time}");
    }
}

#[test]
fn a_later_frame_is_the_one_that_a_new_rain_draws() {
    let mut used = rain();
    for (width, height, frame) in [(61, 47, 0), (61, 47, 1), (61, 47, 2), (61, 47, 900), (47, 61, 900), (61, 47, 3)] {
        let time = frame as f32 / 30.0;
        let image = used.draw(width, height, time);
        assert!(image.is_some() && image == rain().draw(width, height, time), "{width} x {height}, {frame}");
    }
}

#[test]
fn a_reused_buffer_has_the_pixels_of_a_fresh_rain() {
    let mut used = rain();
    let mut pixels = Vec::new();
    for (width, height, time) in [
        (61, 47, 0.0),
        (61, 47, 0.0),
        (61, 47, 1.0 / 30.0),
        (61, 47, 2.0 / 30.0),
        (61, 47, 5.0),
        (61, 47, -3.0),
        (61, 47, -3.0),
        (61, 47, 5.0),
        (60, 48, 5.0),
        (1, 48, 5.0),
        (61, 47, 5.0),
    ] {
        pixels.resize(width * height * 4, 0);
        pixels.fill(127);
        assert!(used.draw_into(width, height, time, &mut pixels));
        assert_eq!(pixels, rain().draw(width, height, time).unwrap().pixels, "{width} x {height}, {time}");
    }
}

#[test]
fn the_middle_column_of_an_odd_width_stays_empty() {
    let image = rain().draw(41, 30, 5.0).expect("a frame");
    let pixels = image.pixels.as_chunks::<4>().0;
    let columns = (0..41).map(|column| pixels.iter().skip(column).step_by(41).all(|pixel| *pixel == [0; 4]));
    assert_eq!(
        columns.enumerate().filter(|(_, is_empty)| *is_empty).map(|(column, _)| column).collect::<Vec<_>>(),
        [20]
    );
}

#[test]
fn the_button_needs_every_state_and_a_canvas() {
    let mut states = vec![[0.0; 4]; STATES];
    states[0] = [0.0, 1.0, 0.0, 0.0];
    assert!(draw_track(&track(&states, canvas(100.0, 80.0))).is_some());
    assert!(draw_track(&track(&states[1..], canvas(100.0, 80.0))).is_none());
    let longest = LONGEST_CANVAS as f32;
    for (width, height) in [(0.4, 80.0), (100.0, 0.0), (longest + 1.0, 80.0), (100.0, longest + 1.0), (f32::NAN, 80.0)]
    {
        assert!(draw_track(&track(&states, canvas(width, height))).is_none(), "{width} x {height}");
        let dust = Dust {
            grains: &[[50.0, 40.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0]],
            background: 1.0,
            canvas: canvas(width, height),
            origin: [0.0; 2],
        };
        assert!(draw_grains(&dust).is_none(), "{width} x {height}");
    }
    let image = draw_track(&track(&states, canvas(longest, 1.0))).expect("a row");
    assert_eq!((image.width, image.height), (LONGEST_CANVAS, 1));
}

#[test]
fn a_frame_fits_its_buffer_and_leaves_nothing_of_the_one_before() {
    let mut states = vec![[0.0; 4]; STATES];
    states[0] = [40.0, 1.0, 0.5, 0.0];
    let button = track(&states, canvas(100.0, 80.0));
    let (drops, capsule) = (rain().draw(100, 80, 5.0).expect("a frame"), draw_track(&button).expect("a button"));
    for count in [0, 100 * 80 * 4 - 4, 100 * 80 * 4 + 4] {
        let mut other = vec![7; count];
        assert!(!rain().draw_into(100, 80, 5.0, &mut other) && !draw_track_into(&button, &mut other), "{count}");
        assert!(other.iter().all(|level| *level == 7), "{count}");
    }
    let mut used = vec![7; 100 * 80 * 4];
    assert!(rain().draw_into(100, 80, 5.0, &mut used) && used == drops.pixels);
    assert!(draw_track_into(&button, &mut used) && used == capsule.pixels);
}

#[test]
fn a_button_at_rest_is_a_filled_capsule() {
    let mut states = vec![[0.0; 4]; STATES];
    states[0] = [0.0, 1.0, 0.0, 0.0];
    let image = draw_track(&track(&states, canvas(100.0, 78.0))).expect("a button");
    let pixel = |x: usize, y: usize| &image.pixels[(y * 100 + x) * 4..][..4];
    assert_eq!(pixel(50, 39), [64, 128, 255, 255]);
    assert_eq!(pixel(50, 10), [0; 4]);
    assert_eq!(pixel(0, 25), [0; 4]);
}

#[test]
fn a_caption_lies_over_the_button_the_right_way_up() {
    let mut states = vec![[0.0; 4]; STATES];
    states[0] = [0.0, 1.0, 0.0, 1.0];
    let mut letters = [0; 40 * 20 * 4];
    letters[..40 * 10 * 4].fill(255);
    let picture = Picture::new(40, 20, &letters).expect("a caption");
    let caption = Caption { picture, left: 30.0, bottom: 5.0, width: 40.0, height: 20.0 };
    let image = draw_track(&Track { caption: Some(caption), ..track(&states, canvas(100.0, 78.0)) }).expect("a button");
    let pixel = |x: usize, y: usize| &image.pixels[(y * 100 + x) * 4..][..4];
    assert_eq!(pixel(50, 32), [255; 4]);
    assert_eq!(pixel(50, 46), [64, 128, 255, 255]);
    assert_eq!(pixel(20, 32), [64, 128, 255, 255]);
}

#[test]
fn grains_that_cannot_be_seen_are_left_out() {
    let draw = |grains: &[[f32; 8]]| {
        draw_grains(&Dust { grains, background: 0.0, canvas: canvas(100.0, 100.0), origin: [0.0; 2] })
    };
    let grain = |x: f32, radius: f32, alpha: f32| [x, 50.0, radius, alpha, 0.0, 0.0, 0.0, 0.0];
    assert!(draw(&[]).is_none());
    for hidden in [
        grain(50.0, 0.0, 1.0),
        grain(50.0, -1.0, 1.0),
        grain(50.0, 2.0, 0.0),
        grain(-50.0, 2.0, 1.0),
        grain(50.0, f32::NAN, 1.0),
        grain(50.0, 2.0, f32::NAN),
    ] {
        assert!(draw(&[hidden]).is_none(), "{hidden:?}");
        let both = draw(&[hidden, grain(50.0, 2.0, 1.0)]);
        assert_eq!(both, draw(&[grain(50.0, 2.0, 1.0)]));
    }
    let grains = draw(&[grain(50.0, 2.0, 1.0)]).expect("a grain");
    assert_eq!((grains.left, grains.top, grains.image.width, grains.image.height), (48, 48, 5, 5));
}
