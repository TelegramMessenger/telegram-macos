use crate::tiff_pixels;
use crate::writer::{self, Mab, gamma_curve, identity_curves, number};

const START: usize = 144;

fn shown(space: &str, profile: &[u8]) -> Vec<u8> {
    let (samples, photometric) = if space == "CMYK" { (4, 5) } else { (3, 2) };
    let colors = [64, 128, 192, 30, 200, 40, 90, 0, 10, 20, 30, 40];
    tiff_pixels(&writer::tiff(12 / samples, 8, samples, photometric, 0, profile, &colors), None)
}

fn assert_used(space: &str, profile: &[u8]) {
    assert_ne!(shown(space, profile), shown(space, &[]));
}

fn assert_refused(space: &str, profile: &[u8]) {
    assert_eq!(shown(space, profile), shown(space, &[]));
}

fn put(bytes: &mut [u8], place: usize, value: usize) {
    bytes[place..place + 4].copy_from_slice(&number(value as i64, 4));
}

fn lab(space: &str, tag: Vec<u8>) -> Vec<u8> {
    writer::profile(4, space, "Lab ", 0, &[("A2B0", tag)])
}

fn curves_only() -> Vec<u8> {
    Mab::of_curves(3, identity_curves(3)).bytes()
}

fn grid(space: &str, sides: &[u8]) -> Vec<u8> {
    let channels = sides.len();
    let table = |_: &[i64]| [0x4000, 0x8080, 0x8080];
    let mab = Mab {
        precision: 1,
        sides,
        a_curves: identity_curves(channels),
        table: Some(&table),
        ..Mab::of_curves(channels as u8, identity_curves(3))
    };
    lab(space, mab.bytes())
}

#[test]
fn tags_after_the_declared_end_are_refused() {
    let light = |x| [b"XYZ \0\0\0\0".to_vec(), [x, 0.3, 0.2].into_iter().flat_map(writer::fixed).collect()].concat();
    let tags = [("rXYZ", light(0.5)), ("gXYZ", light(0.3)), ("bXYZ", light(0.1))];
    let curves = ["rTRC", "gTRC", "bTRC"].map(|name| (name, gamma_curve(1.0)));
    let mut profile = writer::profile(4, "RGB ", "XYZ ", 0, &[&tags[..], &curves].concat());
    assert_used("RGB ", &profile);
    let size = profile.len();
    for missing in [1, 4] {
        put(&mut profile, 0, size - missing);
        assert_refused("RGB ", &profile);
    }
}

#[test]
fn a_directory_longer_than_the_profile_is_refused() {
    let mut profile = lab("RGB ", curves_only());
    assert_used("RGB ", &profile);
    for size in [START - 4, START - 1] {
        put(&mut profile, 0, size);
        assert_refused("RGB ", &profile);
    }
}

#[test]
fn a_table_off_a_word_boundary_is_refused() {
    for shift in 0..=4 {
        let mut profile = lab("RGB ", curves_only());
        profile.splice(START..START, vec![0; shift]);
        let size = profile.len();
        put(&mut profile, 0, size);
        put(&mut profile, 136, START + shift);
        if shift % 4 == 0 { assert_used("RGB ", &profile) } else { assert_refused("RGB ", &profile) }
    }
}

#[test]
fn curves_off_a_word_boundary_are_refused() {
    for shift in 0..=4 {
        let mut tag = curves_only();
        let place = tag.len() + shift;
        tag.resize(place, 0);
        tag.extend(identity_curves(3).concat());
        put(&mut tag, 12, place);
        let profile = lab("RGB ", tag);
        if shift % 4 == 0 { assert_used("RGB ", &profile) } else { assert_refused("RGB ", &profile) }
    }
}

#[test]
fn input_curves_without_a_grid_are_refused() {
    let mut tag = curves_only();
    assert_used("RGB ", &lab("RGB ", tag.clone()));
    put(&mut tag, 28, 32);
    assert_refused("RGB ", &lab("RGB ", tag));
}

#[test]
fn an_rgb_grid_has_at_most_65_points_on_a_side() {
    assert_used("RGB ", &grid("RGB ", &[65, 2, 2]));
    assert_used("RGB ", &grid("RGB ", &[2, 2, 65]));
    assert_refused("RGB ", &grid("RGB ", &[66, 2, 2]));
    assert_refused("RGB ", &grid("RGB ", &[2, 2, 66]));
}

#[test]
fn an_ink_grid_has_at_most_33_points_on_a_side() {
    assert_used("CMYK", &grid("CMYK", &[33, 2, 2, 2]));
    assert_used("CMYK", &grid("CMYK", &[2, 2, 2, 33]));
    assert_refused("CMYK", &grid("CMYK", &[34, 2, 2, 2]));
    assert_refused("CMYK", &grid("CMYK", &[2, 2, 2, 34]));
}
