use telegram_images::bitstream::holds_one_picture;

fn configuration(width_bits: u8) -> Vec<u8> {
    let mut configuration = vec![0; 23];
    configuration[0] = 1;
    configuration[21] = width_bits;
    configuration
}

fn hevc_unit(kind: u8, length: usize, first_slice: bool) -> Vec<u8> {
    let mut unit = (length as u32).to_be_bytes().to_vec();
    unit.extend([kind << 1, 1, if first_slice { 0x80 } else { 0 }]);
    unit.resize(4 + length, 9);
    unit
}

#[test]
fn one_hevc_picture_is_found() {
    let data = [hevc_unit(1, 10, true), hevc_unit(1, 10, false)].concat();
    assert!(holds_one_picture(false, &configuration(3), &data));
    assert!(!holds_one_picture(false, &configuration(3), &[data.clone(), hevc_unit(1, 10, true)].concat()));
    assert!(!holds_one_picture(false, &configuration(3), &[]));
}

#[test]
fn hevc_limits_refuse() {
    let many: Vec<u8> = (0..1025).flat_map(|_| hevc_unit(1, 3, false)).collect();
    assert!(!holds_one_picture(false, &configuration(3), &[hevc_unit(1, 5, true), many].concat()));
    let side_data = hevc_unit(40, 40_000, false).repeat(2);
    assert!(!holds_one_picture(false, &configuration(3), &[hevc_unit(1, 5, true), side_data].concat()));
    assert!(!holds_one_picture(false, &configuration(3), &[hevc_unit(1, 5, true), hevc_unit(33, 5, false)].concat()));
    assert!(!holds_one_picture(false, &configuration(3), &[hevc_unit(1, 5, true), vec![0, 0, 0, 1, 2]].concat()));
    assert!(!holds_one_picture(false, &configuration(3), &[0, 0, 0, 9, 2, 1]));
    assert!(!holds_one_picture(false, &configuration(3), &[0, 0, 0]));
    let mut start_code = hevc_unit(1, 8, true);
    start_code[8] = 0;
    start_code[9] = 0;
    start_code[10] = 1;
    assert!(!holds_one_picture(false, &configuration(3), &start_code));
    assert!(!holds_one_picture(false, &configuration(3)[..22], &hevc_unit(1, 5, true)));
}

#[test]
fn av1_units_and_refusals() {
    assert!(holds_one_picture(true, &[], &[3 << 3 | 2, 2, 7, 7]));
    assert!(!holds_one_picture(true, &[], &[3 << 3 | 2, 2, 7, 7, 6 << 3 | 2, 0]));
    assert!(!holds_one_picture(true, &[], &[3 << 3 | 2, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff]));
    assert!(!holds_one_picture(true, &[], &[3 << 3 | 2, 9, 7]));
    assert!(!holds_one_picture(true, &[], &[3 << 3 | 2]));
    assert!(!holds_one_picture(true, &[], &[3 << 3 | 4]));
    assert!(!holds_one_picture(true, &[], &[0, 0]));
    let many: Vec<u8> = (0..1025).flat_map(|_| [2 << 3 | 2, 0]).collect();
    assert!(!holds_one_picture(true, &[], &many));
}

fn tile_settings(sets: u16) -> Vec<u8> {
    let mut settings = configuration(3);
    settings[22] = 1;
    settings.push(33);
    settings.extend(sets.to_be_bytes());
    settings.extend([0, 4, 66, 1, 128, 0].repeat(sets.into()));
    settings
}

const SLICE: &[u8] = &[0, 0, 0, 4, 38, 1, 128, 0];
const FILLER: &[u8] = &[0, 0, 0, 4, 76, 1, 128, 0];

#[test]
fn tile_hevc_has_one_picture_and_external_parameter_sets() {
    let mut settings = tile_settings(1);
    let data = [&[0, 0, 0, 4, 78, 1, 128, 0][..], SLICE, &[0, 0, 0, 4, 38, 1, 0, 0]].concat();
    assert!(holds_one_picture(false, &settings, &data));
    assert!(!holds_one_picture(false, &settings, &SLICE.repeat(2)));
    assert!(!holds_one_picture(false, &settings, &[&[0, 0, 0, 4, 66, 1, 128, 0][..], SLICE].concat()));
    assert!(!holds_one_picture(false, &tile_settings(2), SLICE));
    assert!(!holds_one_picture(false, &settings, &[]));
    assert!(!holds_one_picture(false, &settings, &[0, 0, 0, 9, 38, 1, 128]));
    settings[0] = 0;
    assert!(!holds_one_picture(false, &settings, SLICE));
}

#[test]
fn tile_hevc_start_codes_in_data_and_settings() {
    let settings = tile_settings(1);
    for last in 0..=2 {
        let data = [&[0, 0, 0, 7, 76, 1, 128, 0, 0, last, 9][..], SLICE].concat();
        assert!(!holds_one_picture(false, &settings, &data));
        let mut extra = settings.clone();
        extra[22] = 2;
        extra.extend([32, 0, 1, 0, 6, 64, 1, 0, 0, last, 9]);
        assert!(!holds_one_picture(false, &extra, SLICE));
    }
    let escaped = [&[0, 0, 0, 7, 76, 1, 128, 0, 0, 3, 1][..], SLICE].concat();
    assert!(holds_one_picture(false, &settings, &escaped));
}

#[test]
fn tile_and_configuration_unit_boundaries() {
    for (count, accepted) in [(1024, true), (1025, false)] {
        let hevc = [FILLER.repeat(count - 1), SLICE.to_vec()].concat();
        assert_eq!(holds_one_picture(false, &tile_settings(1), &hevc), accepted);
        let av1 = [vec![0x0a, 1, 0], [0x2a, 1, 0].repeat(count - 2), vec![0x32, 1, 0]].concat();
        assert_eq!(holds_one_picture(true, &[], &av1), accepted);
    }
    for (arrays, units, accepted) in [(3, 1020u16, true), (3, 1021, false), (4, 1020, false)] {
        let mut settings = tile_settings(1);
        settings[22] = arrays;
        settings.push(32);
        settings.extend(units.to_be_bytes());
        settings.extend([0, 4, 64, 1, 128, 0].repeat(units.into()));
        settings.extend([34, 0, 0].repeat(usize::from(arrays - 2)));
        assert_eq!(holds_one_picture(false, &settings, SLICE), accepted);
    }
}

#[test]
fn tile_side_data_limit_excludes_slices() {
    let settings = tile_settings(1);
    for (length, accepted) in [(65536u32, true), (65537, false)] {
        let mut data = length.to_be_bytes().to_vec();
        data.extend([78, 1]);
        data.resize(4 + length as usize, 1);
        data.extend(SLICE);
        assert_eq!(holds_one_picture(false, &settings, &data), accepted);
    }
    let mut picture = 100004u32.to_be_bytes().to_vec();
    picture.extend(&SLICE[4..]);
    picture.extend([1; 100000]);
    assert!(holds_one_picture(false, &settings, &picture));
}

#[test]
fn tile_av1_still_units_and_one_complete_frame() {
    let picture = [0x0a, 1, 0, 0x32, 1, 0];
    let still = [0x12, 0, 0x0a, 1, 0, 0x2a, 1, 0, 0x32, 1, 0, 0x7a, 1, 0];
    assert!(holds_one_picture(true, &[], &still));
    assert!(holds_one_picture(true, &[], &picture));
    for kind in [0, 7, 8, 9, 14] {
        let extra = [picture.as_slice(), &[kind << 3 | 2, 1, 0]].concat();
        assert!(!holds_one_picture(true, &[], &extra), "{kind}");
    }
    assert!(!holds_one_picture(true, &[], &[0x0a, 1, 0, 0x32, 1, 0, 0x32, 1, 0]));
    assert!(!holds_one_picture(true, &[], &picture[..3]));
    assert!(!holds_one_picture(true, &[], &[0x32, 9, 0]));
    assert!(!holds_one_picture(true, &[], &[0x32, 0x80]));
}
