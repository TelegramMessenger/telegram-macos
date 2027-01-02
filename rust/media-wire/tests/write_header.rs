use telegram_media_wire::{Command, Format, Pictures, Sounds, write_header};

fn equals(fields: &[i64], command: Command<'_>) {
    let mut data = write_header(fields).unwrap();
    match command {
        Command::Supply { bytes: Some(b), .. } | Command::Write { bytes: b, .. } => data.extend_from_slice(b),
        _ => {}
    }
    assert_eq!(data, command.data().unwrap());
}

#[test]
fn written_commands_match_the_existing_encoder_even_before_validation() {
    for id in [i64::MIN, 0, 1, i64::MAX] {
        equals(&[8, id, 99, 0, -1], Command::FirstFrame { stream: id, size: 99, width: 0, height: -1 });
        for pixels in [i32::MIN, 0, 1, i32::MAX] {
            equals(&[2, id, 12, 0, 1, 1, pixels.into()], Command::Open {
                stream: id, size: 12, audio: false, hardware: true, ignore_edit_list: true, edit_pixels: pixels,
            });
        }
        for n in [0, 1, 16, 17, 40] {
            let frames = vec![id; n];
            let fields = |prefix: &[i64]| [prefix, &frames].concat();
            equals(&fields(&[3, id]), Command::Read { stream: id, released: frames.clone() });
            equals(&fields(&[6, id]), Command::Release { stream: id, frames: frames.clone() });
            equals(&fields(&[5, id, -12, 0]), Command::Seek { stream: id, value: -12, timescale: 0, released: frames.clone() });
        }
    }
}

#[test]
fn only_the_header_crosses_for_large_packets() {
    equals(&[4, 3, 0, -1], Command::Supply { stream: 3, offset: 0, bytes: None });
    for n in [0, 2, 524288, 524289] {
        let payload = vec![9; n];
        equals(&[4, 3, -5, n as i64], Command::Supply { stream: 3, offset: -5, bytes: Some(&payload) });
        equals(&[13, 4, 8, n as i64], Command::Write { stream: 4, time: 8, bytes: &payload });
    }
    for bytes in [12441600, 12441601, i64::from(u32::MAX)] {
        let header = write_header(&[13, 1, 5, bytes]).unwrap();
        assert_eq!(header.len(), 20);
        assert_eq!(&header[16..], &(bytes as u32).to_be_bytes());
    }
}

#[test]
fn picture_and_sound_formats_keep_their_signed_fields_and_flags() {
    let format = Format::Pictures(Pictures {
        width: 1024, height: 720, thousandths_of_frame_rate: -1, key_frame_interval: 60,
        timescale: 48000, bit_rate: 10000, is_bt601: true, is_full_range: false,
    });
    equals(&[12, 2, 1, 1024, 720, -1, 60, 48000, 10000, 1, 0], Command::Encode { stream: 2, format });
    let format = Format::Sounds(Sounds { input_rate: -1, input_channels: 1, rate: 0, channels: 2, bit_rate: 0 });
    equals(&[12, 3, 0, -1, 1, 0, 2, 0], Command::Encode { stream: 3, format });
}

#[test]
fn wrong_shapes_or_fields_outside_their_swift_type_are_refused() {
    let bigger = i64::from(u32::MAX) + 1;
    for fields in [
        &[][..], &[-1], &[0], &[1], &[7, 1], &[9, 0], &[10, 3], &[11], &[14, 1], &[15], &[bigger + 1], &[2], &[1, 0], &[3], &[4, 1, 2, -2], &[4, 1, 2, bigger],
        &[5, 5, 0, i64::MAX], &[7, 1, 2], &[8, 1, 2, 3, i64::MIN], &[9, 2], &[9, -1], &[10, -1], &[10, bigger],
        &[12, 2, 0, 3], &[12, 2, 1, 1, 2, 3, 4, 5, 6, 0, 2], &[13, 1, 2, -1], &[13, 1, 2, bigger],
    ] {
        assert_eq!(write_header(fields), None, "{fields:?}");
    }
}
