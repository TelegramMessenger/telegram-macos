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
