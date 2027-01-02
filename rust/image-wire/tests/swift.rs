#![forbid(unsafe_code)]

mod line;

#[test]
fn recorded_swift_answers() {
    let mut checked = 0;
    for (number, row) in include_str!("swift.txt").lines().enumerate() {
        let (input, answer) = row.split_once('\t').unwrap();
        assert_eq!(line::answer(input), answer, "line {}", number + 1);
        checked += 1;
    }
    assert!(checked > 100);
}

#[test]
fn counts_that_promise_more_and_deep_trees_are_refused() {
    use telegram_image_wire::*;
    let mut head = vec![0; 57];
    head.extend([0, 0, 0, 0]);
    for _ in 0..1_000_000 {
        head.extend([5, 0, 0, 0, 1]);
    }
    assert_eq!(Reply::decode(&head), None);
    head.truncate(61);
    head.extend([4, 0xff, 0xff, 0xff, 0xff]);
    assert_eq!(Reply::decode(&head), None);
    assert_eq!(Request::decode(&vec![0xff; 2 << 20]), None);
}

#[test]
fn the_largest_scale_is_four() {
    use telegram_image_wire::*;
    let mut head = Vec::new();
    head.extend(1024_i64.to_be_bytes());
    head.extend([0; 8 + 1 + 10 + 2]);
    head.extend(1.0_f64.to_bits().to_be_bytes());
    head.extend([0; 3 + 8 + 4 + 4]);
    let mut request = Request::decode(&head).unwrap();
    request.scale = 4.0;
    assert!(request.has_valid_options());
    request.scale = 4.000_001;
    assert!(!request.has_valid_options());
}

#[test]
fn properties_are_read_to_depth_six() {
    use telegram_image_wire::*;
    let reply = |arrays: usize| {
        let mut head = vec![0; 7 * 8 + 1 + 4];
        head.extend([4, 0, 0, 0, 1, 0, 0, 0, 1, b'a']);
        for _ in 0..arrays {
            head.extend([5, 0, 0, 0, 1]);
        }
        head.extend([0, 1]);
        head
    };
    assert!(Reply::decode(&reply(5)).is_some());
    assert_eq!(Reply::decode(&reply(6)), None);
}

#[test]
fn reply_prefix_and_stripped_decode() {
    use telegram_image_wire::*;
    let cs = vec![0x3C; 8192];
    let make = |color_space: Option<&[u8]>| {
        Reply {
            width: 64,
            height: 64,
            count: 1,
            orientation: 1,
            pixel_width: 0,
            pixel_height: 0,
            row_bytes: 0,
            opaque: true,
            type_name: Some("public.png"),
            color_space,
            named_color_space: Some(1),
            source_bits_per_component: Some(8),
            properties: vec![("k", Property::Integer(9))],
        }
        .encode()
    };
    let full = make(Some(&cs));
    let (meta_len, cs_len) = Reply::read_prefix_header(&full).unwrap();
    assert_eq!(cs_len as usize, cs.len());
    let stripped = [&full[..meta_len], &full[meta_len + cs.len()..]].concat();
    let (reply, span) = Reply::decode_stripped(&stripped).unwrap();
    assert_eq!((reply.type_name, span), (Some("public.png"), Some((meta_len as u64, cs.len() as u64))));

    let empty = make(Some(&[]));
    assert_eq!(Reply::decode_stripped(&empty).unwrap().1, Some((0, 0)));
    let absent = make(None);
    assert_eq!(Reply::decode_stripped(&absent).unwrap().1, None);
    let oversized = make(Some(&vec![0; MAXIMUM_COLOR_SPACE_BYTES + 1]));
    assert_eq!(Reply::read_prefix_header(&oversized), None);
}

#[test]
fn png_reply_limits_nested_dictionaries_and_arrays() {
    use telegram_image_wire::Reply;

    let mut prefix = [2_i64, 1, 1, 1, 2, 1, 8].map(i64::to_be_bytes).concat();
    prefix.extend([0, 1, 0, 0, 0, 10]);
    prefix.extend(b"public.png");
    prefix.extend([0; 3]);
    for depth in [2, 7, 100_000] {
        for tag in [4, 5] {
            let mut head = prefix.clone();
            for level in 0..depth {
                let kind = if level == 0 { 4 } else { tag };
                head.extend([kind, 0, 0, 0, 1]);
                if kind == 4 {
                    head.extend([0, 0, 0, 1, b'n']);
                }
            }
            head.push(1);
            head.extend(1_i64.to_be_bytes());
            assert_eq!(Reply::decode(&head).is_some(), depth == 2, "{depth} {tag}");
            if head.len() > 4096 {
                assert_eq!(Reply::read_prefix_header(&head[..323]).unwrap().1, 0);
                assert!(Reply::decode_stripped(&head).is_none());
            }
        }
    }
}

#[test]
fn packed_and_padded_bgra() {
    use telegram_image_wire::valid_surface;
    let bgra = 0x4247_5241;
    let accepts = |row, allocated| valid_surface(8, 4, bgra, 4, 0, row, allocated);
    assert!(accepts(32, 128));
    assert!(accepts(64, 4096));
    assert!(accepts(32 + 4096, (32 + 4096) * 4));
    assert!(!accepts(32 + 4100, (32 + 4100) * 4));
    assert!(!accepts(31, 128));
    assert!(!accepts(33, 4096));
    assert!(!accepts(32, 127));
    assert!(!valid_surface(8, 4, 0x5247_4241, 4, 0, 32, 128));
    assert!(!valid_surface(8, 4, bgra, 8, 0, 32, 128));
    assert!(!valid_surface(8, 4, bgra, 4, 1, 32, 128));
}

#[test]
fn dimensions_and_allocation_ceiling() {
    use telegram_image_wire::{MAXIMUM_OUTPUT_BYTES as LIMIT, valid_surface};
    let accepts = |w, h, row, allocated| valid_surface(w, h, 0x4247_5241, 4, 0, row, allocated);
    assert_eq!(LIMIT, 64 << 20);
    assert!(accepts(4096, 4096, 16384, LIMIT));
    assert!(!accepts(4096, 4097, 16384, LIMIT));
    assert!(!accepts(8, 4, 32, LIMIT + 1));
    assert!(!accepts(0, 4, 32, 128));
    assert!(!accepts(8, -1, 32, 128));
    assert!(!accepts(i64::MAX, i64::MAX, i64::MAX, i64::MAX));
    assert!(!accepts(8, 4, i64::MAX, i64::MAX));
}

#[test]
fn only_one_pixel_source_can_travel_in_a_reply() {
    use telegram_image_wire::{MAXIMUM_OUTPUT_BYTES as LIMIT, valid_payload};
    assert!(valid_payload(0, false));
    assert!(valid_payload(0, true));
    assert!(valid_payload(LIMIT, false));
    assert!(!valid_payload(1, true));
    assert!(!valid_payload(LIMIT + 1, false));
    assert!(!valid_payload(-1, false));
}

#[test]
fn reply_pixels_need_exact_geometry() {
    use telegram_image_wire::valid_pixels;
    let valid = |w, h, row, count| valid_pixels(w, h, 4, row, count, 8192);
    assert!(valid(3, 2, 12, 24));
    assert!(valid(3, 2, 64, 128));
    assert!(valid_pixels(3, 2, 8, 64, 128, 8192));
    assert!(!valid(3, 2, 64, 64 + 12), "short final row");
    assert!(!valid(3, 2, 64, 129));
    assert!(!valid(3, 2, 8, 16));
    assert!(!valid(3, 2, 14, 28));
    assert!(!valid(3, 2, 12 + 4100, (12 + 4100) * 2));
    assert!(!valid_pixels(3, 2, 3, 9, 18, 8192));
    assert!(!valid(8193, 1, 32772, 32772));
    assert!(!valid_pixels(3, 2, 4, 12, 24, 2));
    assert!(!valid(0, 2, 12, 24));
    assert!(!valid(-3, -2, 12, 24));
    assert!(!valid(i64::MAX, i64::MAX, i64::MAX, 24));
    assert!(!valid(3, 2, i64::MAX, 24));
    assert!(!valid(8192, 8192, 32768, 32768 * 8192));
}

#[test]
fn plugin_options_reject_profiles_and_slots() {
    use telegram_image_wire::*;
    let mut head = Vec::new();
    head.extend(512_i64.to_be_bytes());
    head.extend([0; 8]);
    head.extend([Format::PluginPng as u8, 1, 1]);
    head.extend([0; 8 + 2]);
    head.extend(1.0_f64.to_be_bytes());
    head.extend([0; 3 + 8 + 4 + 4]);
    let mut request = Request::decode(&head).unwrap();
    assert!(request.has_valid_options());
    request.profile = Some(&[]);
    assert!(!request.has_valid_options());
    request.profile = None;
    request.svg_slots.push(SvgSlot::new(&[0; 16], 2, 2, false).unwrap());
    assert!(!request.has_valid_options());
}

#[test]
fn needs_thumbnail_and_scaled_size() {
    use telegram_image_wire::{needs_thumbnail, scaled_size};
    assert!(needs_thumbnail(100, 100, 4096, true));
    assert!(!needs_thumbnail(100, 100, 100, false));
    assert!(needs_thumbnail(101, 100, 100, false));
    assert!(needs_thumbnail(4096, 4097, 8192, false));
    assert_eq!(scaled_size(200, 100, 400), [200, 100]);
    assert_eq!(scaled_size(200, 100, 100), [100, 50]);
    assert_eq!(scaled_size(1000, 1, 10), [10, 1]);
    assert_eq!(scaled_size(201, 101, 100), [100, 50]);
}

#[test]
fn frame_outside_the_animation_is_rejected() {
    use telegram_image_wire::valid_frame;
    assert!(!valid_frame(0, 0));
    assert!(valid_frame(4095, 4096));
    assert!(!valid_frame(0, 4097));
    for index in [-1, 3, 4096, i64::MAX] {
        assert!(!valid_frame(index, 3));
    }
}

#[test]
fn raster_cost_includes_high_bit_depth_and_webp() {
    use telegram_image_wire::raster;
    assert_eq!(raster(32, 32, 0, 32, false, false), Some([32768, 1]));
    assert_eq!(raster(32, 32, 0, 8, false, true), Some([40960, 1]));
    assert_eq!(raster(10000, 10000, 64, 8, false, false), Some([800000000, 1]));
    assert_eq!(raster(i64::MAX, 1, 0, 8, false, false), None);
}

#[test]
fn subsampling_still_covers_the_requested_size() {
    use telegram_image_wire::raster;
    for (maximum, factor) in [(4096, 1), (4032, 2), (2016, 4), (64, 8)] {
        for (width, height) in [(8064, 6048), (6048, 8064)] {
            for (depth, stride) in [(8, 8), (10, 16), (16, 16), (32, 32)] {
                let bytes = (width / factor) * (height / factor) * stride;
                assert_eq!(raster(width, height, maximum, depth, true, false), Some([bytes, factor]));
            }
        }
    }
    for (maximum, w, h, factor) in [(100, 101, 50, 8), (101, 201, 100, 4), (400, 401, 200, 2), (401, 801, 400, 1)] {
        assert_eq!(raster(801, 400, maximum, 8, true, false), Some([w * h * 8, factor]));
    }
    assert_eq!(raster(801, 400, 100, 8, false, false), Some([801 * 400 * 8, 1]));
}

#[test]
fn output_allocation_includes_only_required_padding() {
    use telegram_image_wire::{MAXIMUM_OUTPUT_BYTES, allocation_bytes};
    assert_eq!(allocation_bytes(128, 1, 16384), Some(16384));
    assert_eq!(allocation_bytes(128, 129, 16384), Some(32768));
    assert_eq!(allocation_bytes(128, 129, 1), Some(16512));
    assert_eq!(allocation_bytes(8192, 8192, 4096), Some(MAXIMUM_OUTPUT_BYTES));
    for (row, height, alignment) in [
        (8192, 8192, 4097), (i64::MAX, 2, 1), (1, i64::MAX, 1), (1, 1, i64::MAX), (1, 1, 0), (0, 1, 1), (1, -1, 1),
    ] {
        assert_eq!(allocation_bytes(row, height, alignment), None);
    }
}

#[test]
fn thumbnail_area_before_native_row_alignment() {
    use telegram_image_wire::{MAXIMUM_OUTPUT_BYTES as LIMIT, thumbnail_side};
    assert_eq!(thumbnail_side(10000, 10000, 8192, 4, LIMIT), Some(4096));
    assert_eq!(thumbnail_side(12000, 1000, 8192, 4, LIMIT), Some(8192));
    assert_eq!(thumbnail_side(65, 37, 8192, 4, LIMIT), Some(65));
    assert_eq!(thumbnail_side(37, 65, 8192, 4, LIMIT), Some(65));
    assert_eq!(thumbnail_side(65, 37, 32, 4, LIMIT), Some(32));
    assert_eq!(thumbnail_side(4096, 4096, 8192, 8, LIMIT), Some(2896));
    assert_eq!(thumbnail_side(4096, 4096, 8192, 4, LIMIT / 2), Some(2896));
    assert_eq!(thumbnail_side(1, 1, 1, 3, LIMIT), None);
}
