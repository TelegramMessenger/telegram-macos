mod canvas;

use std::collections::BTreeSet;
use std::f64::consts::{FRAC_PI_2, FRAC_PI_4, PI};
use std::ops::RangeInclusive;

use canvas::{LINEAR, PLAIN, bytes, color, image, moved};
use telegram_headless_pictures::{ColorSpace, Effect, Picture, Rect, Renderer, Transform};

fn picture(width: usize, height: usize, pixel: impl Fn(usize, usize) -> [u8; 4]) -> Picture<'static> {
    let pixels = (0..width * height).flat_map(|index| pixel(index % width, index / width)).collect();
    image(width, height, ColorSpace::Srgb, pixels)
}

fn stripes(width: usize, height: usize, across: bool) -> Picture<'static> {
    picture(width, height, |x, y| if (if across { x } else { y }) % 2 == 0 { [0, 0, 0, 255] } else { [255; 4] })
}

fn drawn(renderer: Renderer, picture: &Picture<'_>, width: usize, height: usize) -> Vec<u8> {
    let bytes = bytes(renderer, picture, Rect::new(0.0, 0.0, width as f64, height as f64));
    assert_eq!(bytes.len(), width * height * 4);
    bytes
}

fn plain(picture: &Picture<'_>, width: usize, height: usize) -> Vec<u8> {
    drawn(PLAIN, picture, width, height)
}

fn check(bytes: &[u8], width: usize, height: usize, expected: RangeInclusive<u8>, edge: usize) {
    let values: BTreeSet<u8> = (edge..height - edge)
        .flat_map(|y| (edge..width - edge).flat_map(move |x| (y * width + x) * 4..(y * width + x) * 4 + 3))
        .map(|at| bytes[at])
        .collect();
    assert!(expected.contains(values.first().unwrap()) && expected.contains(values.last().unwrap()), "{values:?}");
    assert!(bytes.as_chunks::<4>().0.iter().all(|pixel| pixel[3] == 255));
}

fn matrix(m11: f64, m12: f64, m21: f64, m22: f64, x: f64, y: f64) -> Transform {
    Transform { m11, m12, m21, m22, x, y }
}

fn scaled(x: f64, y: f64) -> Transform {
    matrix(x, 0.0, 0.0, y, 0.0, 0.0)
}

fn rotated(angle: f64) -> Transform {
    let (sine, cosine) = angle.sin_cos();
    matrix(cosine, sine, -sine, cosine, 0.0, 0.0)
}

fn brighter(brightness: f64) -> Effect<'static> {
    Effect::ColorControls { brightness, contrast: 1.0, saturation: 1.0 }
}

fn near(one: f64, other: f64, accuracy: f64) {
    assert!((one - other).abs() <= accuracy, "{one} and {other}");
}

#[test]
fn stripes_become_gray_at_each_width() {
    for across in [true, false] {
        let source = stripes(400, 300, across);
        for (width, height) in [(128, 96), (100, 75), (80, 60)] {
            let (w, h) = (width as f64, height as f64);
            check(&plain(&source.resized(w, h), width, height), width, height, 126..=129, 4);
            let scaled = source.transformed(scaled(w / 400.0, h / 300.0));
            check(&plain(&scaled, width, height), width, height, 126..=129, 4);
        }
    }
}

#[test]
fn a_slight_reduction_keeps_the_direct_samples() {
    let kept = plain(&stripes(400, 30, true).resized(380.0, 30.0), 380, 30);
    for x in 0..380 {
        let at = (x as f64 + 0.5) * 400.0 / 380.0 - 0.5;
        let (left, part) = (at.floor(), at - at.floor());
        let value = |i: f64| if i % 2.0 == 0.0 { 0.0 } else { 255.0 };
        near(f64::from(kept[(15 * 380 + x) * 4]), value(left) + (value(left + 1.0) - value(left)) * part, 1.5);
    }
}

#[test]
fn only_the_reduced_axis_is_filtered() {
    let (across, down) = (stripes(400, 30, true), stripes(30, 400, false));
    check(&plain(&across.resized(128.0, 30.0), 128, 30), 128, 30, 126..=129, 4);
    check(&plain(&down.resized(30.0, 128.0), 30, 128), 30, 128, 126..=129, 4);
    let kept = plain(&down.resized(10.0, 400.0), 10, 400);
    for y in 0..400 {
        assert_eq!(kept[y * 40 + 20], if y % 2 == 0 { 0 } else { 255 });
    }
}

#[test]
fn a_reduction_with_a_rotation_or_a_mirror_is_filtered() {
    let source = stripes(400, 300, true);
    let quarter = source.transformed(matrix(0.0, 0.32, -0.32, 0.0, 96.0, 0.0));
    check(&plain(&quarter, 96, 128), 96, 128, 126..=129, 4);
    let mirrored = source.transformed(matrix(-0.32, 0.0, 0.0, 0.32, 128.0, 0.0));
    check(&plain(&mirrored, 128, 96), 128, 96, 126..=129, 4);
    let (c, s) = (0.32 * 0.5_f64.cos(), 0.32 * 0.5_f64.sin());
    let turned = source.transformed(moved(-200.0, -150.0)).transformed(matrix(c, s, -s, c, 20.0, 20.0));
    check(&plain(&turned, 40, 40), 40, 40, 126..=129, 0);
}

#[test]
fn a_rotation_in_radians_keeps_the_edges() {
    let source = picture(16, 8, |_, _| [255; 4]);
    for angle in [FRAC_PI_2, PI, -FRAC_PI_2] {
        let turned = source.transformed(rotated(angle));
        assert_eq!(plain(&turned.resized(4.0, 8.0), 4, 8), [255; 128], "{angle}");
        assert_eq!(plain(&turned.resized(4.0, 4.0), 4, 4), [255; 64], "{angle}");
    }
}

#[test]
fn a_part_of_a_pixel_at_the_edge_stays_opaque() {
    for scale in [matrix(1.5, 0.0, 0.0, 1.0, -4.5, 0.0), matrix(1.1, 0.0, 0.0, 1.1, -3.3, -3.3)] {
        let source = picture(3, 3, |_, _| [255; 4]).transformed(scale);
        for (width, height) in [(4, 3), (2, 3), (3, 2), (2, 2)] {
            let bytes = plain(&source.resized(width as f64, height as f64), width, height);
            assert!(bytes.iter().all(|&byte| byte == 255), "{scale:?} {width} {height}");
        }
    }
}

#[test]
fn a_shear_after_a_move_keeps_the_rows_sharp() {
    let rows = stripes(40, 12, false);
    let direct = rows.transformed(matrix(0.5, 0.0, 0.25, 1.0, 0.0, 0.0));
    let shifted = rows.transformed(moved(0.0, 0.5)).transformed(matrix(0.5, 0.0, 0.25, 1.0, -0.125, -0.5));
    let (expected, found) = (plain(&direct, 20, 12), plain(&shifted, 20, 12));
    let middle = |bytes: &[u8]| (2..10).map(|y| bytes[(y * 20 + 10) * 4]).collect::<Vec<_>>();
    for (one, other) in middle(&found).into_iter().zip(middle(&expected)) {
        assert!(one.abs_diff(other) <= 1);
    }
    assert_eq!(middle(&expected).into_iter().collect::<BTreeSet<_>>(), BTreeSet::from([0, 255]));
}

#[test]
fn whole_rows_give_the_same_pixels_as_single_pixels() {
    for space in [ColorSpace::Srgb, ColorSpace::DisplayP3] {
        for opaque in [true, false] {
            let data = (0..120 * 20 * 4_u64)
                .map(|i| if i % 4 == 3 && opaque { 255 } else { i.wrapping_mul(2_654_435_761 >> 13) as u8 })
                .collect();
            let photo = image(120, 20, space, data);
            for renderer in [PLAIN, LINEAR] {
                let rows = drawn(renderer, &photo.resized(90.0, 15.0), 90, 15);
                let single = drawn(renderer, &photo.transformed(moved(0.0, 0.0)).resized(90.0, 15.0), 90, 15);
                assert_eq!(rows, single, "{space:?} {opaque} {renderer:?}");
                assert!(rows.into_iter().collect::<BTreeSet<_>>().len() > 50);
            }
        }
    }
}

#[test]
fn a_move_before_a_rotation_does_not_change_the_filter() {
    let source = picture(20, 20, |x, _| if x == 8 || x == 9 { [255; 4] } else { [0, 0, 0, 255] });
    let direct = plain(&source.transformed(matrix(0.3, 0.4, -0.4, 0.3, 6.0, -1.0)), 10, 10);
    for step in [1.0, 0.5] {
        let turn = matrix(0.3, 0.4, -0.4, 0.3, 6.0 - 0.3 * step, -1.0 - 0.4 * step);
        let shifted = plain(&source.transformed(moved(step, 0.0)).transformed(turn), 10, 10);
        assert!(direct.iter().zip(&shifted).all(|(one, other)| one.abs_diff(*other) <= 1));
    }
}

#[test]
fn a_reduction_keeps_the_place_of_each_part() {
    let source = picture(80, 40, |x, y| [if x < 40 { 200 } else { 40 }, if y < 20 { 220 } else { 60 }, 0, 255]);
    let at = |bytes: &[u8], x: usize, y: usize, width: usize| [0, 1].map(|part| bytes[(y * width + x) * 4 + part]);
    let upright = plain(&source.resized(20.0, 10.0), 20, 10);
    let found = [at(&upright, 4, 2, 20), at(&upright, 15, 7, 20)];
    for (found, expected) in found.as_flattened().iter().zip([200_u8, 220, 40, 60]) {
        assert!(found.abs_diff(expected) <= 1);
    }
    let mirrored = plain(&source.transformed(matrix(-0.25, 0.0, 0.0, 0.25, 20.0, 0.0)), 20, 10);
    let turned = plain(&source.transformed(matrix(0.0, 0.25, -0.25, 0.0, 10.0, 0.0)), 10, 20);
    for y in 0..10 {
        for x in 0..20 {
            assert_eq!(at(&mirrored, x, y, 20), at(&upright, 19 - x, y, 20));
            assert_eq!(at(&turned, y, x, 10), at(&upright, 19 - x, y, 20));
        }
    }
}

fn lanczos(center: f64, step: f64, length: i64) -> Vec<f64> {
    let mut result = vec![0.0; length as usize];
    for i in -4 * length..=5 * length {
        let x = (i as f64 + 0.5 - center) / step * PI;
        if x.abs() < 3.0 * PI {
            let value = if x == 0.0 { 1.0 } else { x.sin() / x * (x / 3.0).sin() / (x / 3.0) };
            result[i.clamp(0, length - 1) as usize] += value;
        }
    }
    let sum: f64 = result.iter().sum();
    result.into_iter().map(|value| value / sum).collect()
}

#[test]
fn a_shift_between_pixels_matches_a_direct_sum() {
    let value = |x: usize, y: usize| (x * 37 + y * 91 + x * y * 13) % 200 + 20;
    let source = picture(60, 12, |x, y| {
        let gray = value(x, 11 - y) as u8;
        [gray, gray, gray, 255]
    });
    for sign in [1.0, -1.0] {
        let start = if sign > 0.0 { 1.3 } else { 20.3 };
        let first = plain(&source.transformed(matrix(0.3 * sign, 0.0, 0.0, 2.5, start, 0.4)), 32, 32);
        let second = plain(&source.transformed(matrix(0.0, 0.3 * sign, 2.5, 0.0, 0.4, start)), 32, 32);
        for reduced in 5..16 {
            let weights = lanczos((reduced as f64 + 0.5 - start) / (0.3 * sign), 1.0 / 0.3, 60);
            for grown in 5..26 {
                let v = (grown as f64 + 0.5 - 0.4) / 2.5 - 0.5;
                let (low, part) = (v as usize, v.fract());
                let expected: f64 = weights
                    .iter()
                    .enumerate()
                    .map(|(x, weight)| weight * (value(x, low) as f64 * (1.0 - part) + value(x, low + 1) as f64 * part))
                    .sum();
                near(f64::from(first[((31 - grown) * 32 + reduced) * 4]), expected, 0.51);
                near(f64::from(second[((31 - reduced) * 32 + grown) * 4]), expected, 0.51);
            }
        }
    }
}

#[test]
fn a_move_after_the_reduction_blends_its_pixels() {
    let source = picture(8, 8, |x, y| if x < 4 && y < 4 { [200, 200, 200, 255] } else { [100, 100, 100, 255] });
    let source = source.resized(4.0, 4.0);
    let (still, shifted) = (plain(&source, 4, 4), plain(&source.transformed(moved(0.0, -0.5)), 4, 4));
    let average = |one: usize, other: usize| (f64::from(still[one * 4]) + f64::from(still[other * 4])) / 2.0;
    for x in 0..4 {
        near(f64::from(shifted[(4 + x) * 4]), average(x, 4 + x), 1.1);
    }
    assert!(i16::from(still[4 * 4]) - i16::from(still[2 * 4 * 4]) > 60);
    near(f64::from(shifted[2 * 4 * 4]), average(4, 2 * 4), 1.1);
}

#[test]
fn random_pixels_match_a_direct_sum() {
    let mut state = 7_u32;
    let mut random = |limit: u32| {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        ((state >> 16) % (limit + 1)) as u8
    };
    let (width, height) = (97, 61);
    let pixels: Vec<u8> = (0..width * height)
        .flat_map(|_| {
            let alpha = random(255);
            [random(alpha.into()), random(alpha.into()), random(alpha.into()), alpha]
        })
        .collect();
    let source = image(width, height, ColorSpace::Srgb, pixels.clone());
    let weights = |count: usize, length: usize| -> Vec<Vec<f64>> {
        let step = length as f64 / count as f64;
        (0..count).map(|index| lanczos((index as f64 + 0.5) * step, step, length as i64)).collect()
    };
    for (columns, rows) in [(70, 45), (31, 20), (9, 50)] {
        let found = plain(&source.resized(columns as f64, rows as f64), columns, rows);
        let (across, down) = (weights(columns, width), weights(rows, height));
        for y in 0..rows {
            for x in 0..columns {
                let mut sum = [0.0; 4];
                for (j, vertical) in down[y].iter().enumerate().filter(|(_, weight)| **weight != 0.0) {
                    for (i, horizontal) in across[x].iter().enumerate().filter(|(_, weight)| **weight != 0.0) {
                        for (c, sum) in sum.iter_mut().enumerate() {
                            *sum += f64::from(pixels[(j * width + i) * 4 + c]) * horizontal * vertical;
                        }
                    }
                }
                let (alpha, over) = (sum[3].clamp(0.0, 255.0), (sum[3] / 255.0).max(1.0));
                for (c, sum) in sum.into_iter().enumerate() {
                    near(f64::from(found[(y * columns + x) * 4 + c]), (sum / over).clamp(0.0, alpha), 0.51);
                }
            }
        }
    }
}

#[test]
fn an_effect_comes_before_the_reduction() {
    let source = picture(400, 40, |x, _| if x % 2 == 0 { [51, 51, 51, 255] } else { [204, 204, 204, 255] });
    let square = || Effect::Polynomial([0.0, 0.0, 1.0, 0.0]);
    check(&plain(&source.applying(square()).resized(128.0, 20.0), 128, 20), 128, 20, 86..=88, 4);
    check(&plain(&source.resized(128.0, 20.0).applying(square()), 128, 20), 128, 20, 63..=65, 4);
}

#[test]
fn a_dark_side_of_an_edge_stays_at_zero_before_a_later_effect() {
    let source = picture(400, 40, |x, _| if x < 200 { [0, 0, 0, 255] } else { [255; 4] });
    let result = plain(&source.resized(128.0, 20.0).applying(brighter(0.2)), 128, 20);
    for x in 0..64 {
        assert!(result[(10 * 128 + x) * 4] >= 51, "{x}");
    }
}

#[test]
fn a_managed_renderer_averages_light() {
    let result = drawn(LINEAR, &stripes(400, 40, true).resized(128.0, 20.0), 128, 20);
    check(&result, 128, 20, 187..=189, 4);
}

#[test]
fn two_reductions_in_one_picture_stay_apart() {
    let layer = |gray| {
        picture(40, 40, |_, _| [gray, gray, gray, 255]).resized(10.0, 10.0).applying(Effect::Blur { sigma: 1.0 })
    };
    let layers = layer(20).applying(Effect::Dissolve { target: layer(240), amount: 0.5 });
    check(&plain(&layers, 10, 10), 10, 10, 130..=130, 0);
}

#[test]
fn transparent_pixels_do_not_change_the_color() {
    let source = picture(400, 40, |x, _| if x < 200 { [255, 0, 0, 255] } else { [0; 4] });
    let result = plain(&source.resized(100.0, 10.0), 100, 10);
    assert!(result.as_chunks::<4>().0.iter().all(|&[red, green, blue, alpha]| red == alpha && [green, blue] == [0, 0]));
    assert_eq!([result[3], result[399]], [255, 0]);
}

#[test]
fn a_flat_picture_stays_flat_at_the_edges() {
    let source = picture(200, 100, |_, _| [90, 140, 30, 200]);
    for (width, height) in [(1, 1), (3, 2), (77, 41), (199, 99)] {
        let result = plain(&source.resized(width as f64, height as f64), width, height);
        assert_eq!(result, [90, 140, 30, 200].repeat(width * height));
    }
}

#[test]
fn a_picture_that_is_not_reduced_keeps_its_pixels() {
    let source = picture(16, 8, |x, y| [(x * 15) as u8, (y * 30) as u8, (x * y % 255) as u8, 255]);
    let still = plain(&source, 16, 8);
    let turned = plain(&source.transformed(rotated(FRAC_PI_2)).transformed(moved(8.0, 0.0)), 8, 16);
    for y in 0..16 {
        for x in 0..8 {
            assert_eq!(turned[(y * 8 + x) * 4..][..4], still[(x * 16 + 15 - y) * 4..][..4]);
        }
    }
    let grown = plain(&source.resized(32.0, 16.0), 32, 16);
    assert_eq!(grown[(8 * 32 + 1) * 4..][..8], [4, 113, 1, 255, 11, 113, 3, 255]);
}

#[test]
fn a_picture_larger_than_the_tiles_has_no_seams() {
    let source = picture(700, 420, |x, y| [(x * 255 / 699) as u8, (y * 255 / 419) as u8, 0, 255]);
    let result = plain(&source.resized(350.0, 210.0), 350, 210);
    for y in 2..208 {
        for x in 2..348 {
            let expected = |at: usize, last: f64| (at as f64 * 2.0 + 0.5) * 255.0 / last - 0.25;
            near(f64::from(result[(y * 350 + x) * 4]), expected(x, 699.0), 1.1);
            near(f64::from(result[(y * 350 + x) * 4 + 1]), expected(y, 419.0), 1.1);
        }
    }
}

#[test]
fn a_line_longer_than_one_tile_is_reduced() {
    let source = picture(98_304, 1, |_, _| [90, 140, 30, 255]);
    assert_eq!(plain(&source.resized(128.0, 1.0), 128, 1), [90, 140, 30, 255].repeat(128));
}

#[test]
fn a_photo_of_24_megapixels_is_reduced() {
    let photo = image(6000, 4000, ColorSpace::Srgb, vec![255; 6000 * 4000 * 4]);
    let height = if cfg!(debug_assertions) { 16 } else { 853 };
    assert!(plain(&photo.resized(1280.0, 853.0), 1280, height).iter().all(|&byte| byte == 255));
}

#[test]
fn a_shear_is_filtered() {
    let source = stripes(400, 400, false).transformed(matrix(1.0, 0.0, 1.0, 0.25, -250.0, 0.125));
    check(&plain(&source, 100, 60), 100, 60, 126..=129, 10);
}

#[test]
fn an_uneven_scale_after_a_rotation_is_filtered() {
    let (sine, cosine) = FRAC_PI_4.sin_cos();
    let once = matrix(0.1 * cosine, sine, -0.1 * sine, cosine, 5.0, 20.0);
    let source = stripes(400, 400, true).transformed(moved(-200.0, -200.0)).transformed(once);
    check(&plain(&source, 10, 40), 10, 40, 126..=129, 0);
}

#[test]
fn a_moved_picture_is_reduced_like_the_original() {
    let source = picture(100, 4, |x, _| [(x % 2 * 255) as u8, (x * 2) as u8, 0, 255]);
    let shifted = source.transformed(moved(0.5, 0.5));
    assert_eq!(plain(&shifted.resized(90.0, 2.0), 90, 2), plain(&source.resized(90.0, 2.0), 90, 2));
}

#[test]
fn an_overshoot_of_alpha_keeps_the_color() {
    let source = picture(10, 2, |x, _| if x < 5 { [128, 128, 128, 255] } else { [0; 4] });
    for renderer in [PLAIN, LINEAR] {
        let result = drawn(renderer, &source.resized(7.0, 2.0), 7, 2);
        assert_eq!(result[3], 255);
        for pixel in &result.as_chunks::<4>().0[..3] {
            near(f64::from(pixel[0]) * 255.0 / f64::from(pixel[3]), 128.0, 1.0);
        }
    }
}

#[test]
fn an_enormous_value_does_not_stop_the_program() {
    let black = |width| picture(width, 1, |_, _| [0, 0, 0, 255]);
    let bright = black(16).applying(brighter(3.3e38)).resized(8.0, 1.0);
    let result = bright.applying(Effect::Dissolve { target: black(8), amount: 0.5 });
    assert_eq!(drawn(LINEAR, &result, 8, 1), [255; 32]);
}

#[test]
fn the_axis_that_is_not_reduced_is_sampled_once() {
    let source = picture(4, 2, |_, y| if y == 0 { [255; 4] } else { [0, 0, 0, 255] });
    let shifted = source.transformed(moved(0.0, 0.5)).resized(2.0, 2.0);
    let expected = [[255; 4], [255; 4], [0, 0, 0, 255], [0, 0, 0, 255]];
    assert_eq!(plain(&shifted, 2, 2), expected.as_flattened());
}

#[test]
fn values_below_black_stay_for_the_next_effect() {
    let source = picture(4, 4, |_, _| [0, 0, 0, 255]);
    let result = source.applying(brighter(-0.25)).resized(2.0, 2.0).applying(brighter(0.25));
    assert_eq!(drawn(LINEAR, &result, 2, 2), [0, 0, 0, 255].repeat(4));
}

#[test]
fn extreme_sizes_do_not_stop_the_program() {
    let red = Picture::color(color(1.0, 0.0, 0.0, 1.0));
    let far = red.cropped(Rect::new(i64::MIN as f64, 0.0, 4096.0, 8.0));
    assert_eq!(plain(&far.resized(4.0, 4.0), 4, 4).len(), 64);
    let long = red.cropped(Rect::new(0.0, 0.0, 60_000.0, 1.0)).resized(1.0, 1.0);
    assert_eq!(plain(&long, 1, 1), [255, 0, 0, 255]);
}

#[test]
fn too_much_work_gives_no_picture() {
    let strip = Picture::color(color(1.0, 0.0, 0.0, 1.0)).cropped(Rect::new(0.0, 0.0, 1e6, 1e6));
    assert!(PLAIN.image(&strip.resized(10.0, 10.0), Rect::new(0.0, 0.0, 10.0, 10.0)).is_none());
}
