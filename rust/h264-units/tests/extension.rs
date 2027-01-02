use telegram_h264_units::decoder_configuration;

fn bits(fields: &[(u32, u32)]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut count = 0;
    for &(value, length) in fields {
        for shift in (0..length).rev() {
            if count % 8 == 0 {
                out.push(0);
            }
            *out.last_mut().unwrap() |= ((value >> shift & 1) as u8) << (7 - count % 8);
            count += 1;
        }
    }
    out
}

fn ue(value: u32) -> (u32, u32) {
    let length = 32 - (value + 1).leading_zeros();
    (value + 1, 2 * length - 1)
}

fn stream(profile: u8, rest: &[(u32, u32)]) -> Vec<u8> {
    let mut sps = vec![0x67, profile, 0, 40];
    sps.extend(bits(rest));
    let mut all = vec![0, 0, 0, 1];
    all.extend(sps);
    all.extend([0, 0, 0, 1, 0x68, 0xce, 0x38, 0x80, 0, 0, 1, 0x65, 0x88]);
    all
}

fn extension(stream: &[u8]) -> Vec<u8> {
    let config = decoder_configuration(stream).unwrap();
    config[config.len() - 4..].to_vec()
}

#[test]
fn the_extension_tells_the_chroma_format_and_the_bit_depths_of_the_sequence() {
    // ISO/IEC 14496-15, 5.3.3.1.2: chroma_format, bit_depth_luma_minus8 and bit_depth_chroma_minus8 of the SPS.
    let (id, end) = (ue(0), (1, 1));
    // High 4:2:2, 10 bits.
    assert_eq!(extension(&stream(122, &[id, ue(2), ue(2), ue(2), end])), [0xfe, 0xfa, 0xfa, 0]);
    // High 4:4:4 Predictive (profile 244), separate_colour_plane_flag 0, 12 bits luma and 10 bits chroma.
    assert_eq!(extension(&stream(244, &[id, ue(3), (0, 1), ue(4), ue(2), end])), [0xff, 0xfc, 0xfa, 0]);
    // High 10, 4:2:0, 10 bits; Multiview High (118) and Scalable High (86) carry the fields too.
    for profile in [110, 118, 86, 44] {
        assert_eq!(extension(&stream(profile, &[id, ue(1), ue(2), ue(2), end])), [0xfd, 0xfa, 0xfa, 0], "{profile}");
    }
    // High, 4:2:0, 8 bits: the answer that was always given.
    assert_eq!(extension(&stream(100, &[id, ue(1), ue(0), ue(0), end])), [0xfd, 0xf8, 0xf8, 0]);
}

#[test]
fn the_extension_keeps_the_old_answer_when_the_set_cannot_be_read() {
    let too_short = [0, 0, 0, 1, 0x67, 122, 0, 40, 0x80, 0, 0, 0, 1, 0x68, 0xce];
    assert_eq!(extension(&too_short), [0xfd, 0xf8, 0xf8, 0]);
    // A chroma format above 3 is not allowed.
    assert_eq!(extension(&stream(122, &[ue(0), ue(4), ue(0), ue(0), (1, 1)])), [0xfd, 0xf8, 0xf8, 0]);
}

#[test]
fn the_profiles_without_the_fields_have_no_extension() {
    for profile in [66, 77, 88, 0, 255] {
        let config = decoder_configuration(&stream(profile, &[ue(0), ue(2), ue(2), ue(2), (1, 1)])).unwrap();
        assert!(config.ends_with(&[0x68, 0xce, 0x38, 0x80]), "{profile}");
    }
}
