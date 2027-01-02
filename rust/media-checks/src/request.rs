use crate::{MAXIMUM_INPUT_BYTES, accepts_time};
use telegram_media_wire::{Command, Format, Kind, MAXIMUM_RELEASED_FRAMES, header, probe};

pub fn request(portable: bool, kind: u32, bytes: &[u8], length: usize) -> Option<[i64; 4 + MAXIMUM_RELEASED_FRAMES]> {
    let kind = Kind::new(kind)?;
    let mut out = [0; 4 + MAXIMUM_RELEASED_FRAMES];
    if portable && matches!(kind, Kind::Timing | Kind::Metadata | Kind::Artwork) {
        if bytes.len() != length {
            return None;
        }
        let (id, size, fragment) = probe(kind, bytes)?;
        out[..3].copy_from_slice(&[id, size, fragment.into()]);
        return Some(out);
    }
    match header(kind, bytes, length)? {
        Command::WarmUp | Command::Artwork => {}
        Command::Open { stream, size, audio, hardware, ignore_edit_list, edit_pixels } => {
            out[..6].copy_from_slice(&[stream, size, audio.into(), hardware.into(), ignore_edit_list.into(), edit_pixels.into()]);
        }
        Command::Read { stream, released: frames } | Command::Release { stream, frames } => {
            out[0] = stream;
            out[3] = frames.len() as i64;
            out[4..4 + frames.len()].copy_from_slice(&frames);
        }
        Command::Seek { stream, value, timescale, released } => {
            if portable && !accepts_time(value, timescale.into()) {
                return None;
            }
            out[..4].copy_from_slice(&[stream, value, timescale.into(), released.len() as i64]);
            out[4..4 + released.len()].copy_from_slice(&released);
        }
        Command::Supply { stream, offset, bytes } => {
            let count = bytes.map_or(-1, |n| n as i64);
            if portable && count > MAXIMUM_INPUT_BYTES - offset {
                return None;
            }
            out[..3].copy_from_slice(&[stream, offset, count]);
        }
        Command::Write { stream, time, bytes } => out[..3].copy_from_slice(&[stream, time, bytes as i64]),
        Command::Close { stream } | Command::Finish { stream } => out[0] = stream,
        Command::FirstFrame { stream, size, width, height } => {
            out[..4].copy_from_slice(&[stream, size, width.into(), height.into()]);
        }
        Command::Timing { fragment } => out[2] = fragment.into(),
        Command::Metadata { file_extension } => out[2] = file_extension.len() as i64,
        Command::Encode { stream, format: Format::Pictures(p) } => {
            out[..10].copy_from_slice(&[
                stream, 1, p.width.into(), p.height.into(), p.thousandths_of_frame_rate.into(),
                p.key_frame_interval.into(), p.timescale.into(), p.bit_rate.into(), p.is_bt601.into(), p.is_full_range.into(),
            ]);
        }
        Command::Encode { stream, format: Format::Sounds(s) } => {
            out[..7].copy_from_slice(&[
                stream, 0, s.input_rate.into(), s.input_channels.into(), s.rate.into(), s.channels.into(), s.bit_rate.into(),
            ]);
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_media_wire::{MAXIMUM_PICTURE_BYTES, MAXIMUM_SUPPLY_BYTES};

    #[test]
    fn only_supply_and_write_can_leave_the_body_in_the_caller() {
        for (kind, max) in [(Kind::Supply, MAXIMUM_SUPPLY_BYTES), (Kind::Write, MAXIMUM_PICTURE_BYTES)] {
            let mut head = [3i64.to_be_bytes(), 0i64.to_be_bytes()].concat();
            if kind == Kind::Supply {
                head.push(1);
            }
            let count_at = head.len();
            head.extend((max as u32).to_be_bytes());
            let size = head.len() + max;
            let parse = |bytes: &[u8], n| request(false, kind as u32, bytes, n);
            let fields = parse(&head, size).unwrap();
            assert_eq!(fields[..3], [3, 0, max as i64]);
            assert!(parse(&head, size - 1).is_none());
            assert!(parse(&head, size + 1).is_none());
            assert!(parse(&head[..head.len() - 1], size).is_none());
            head.push(7);
            assert_eq!(parse(&head, size), Some(fields));
            head[count_at..count_at + 4].copy_from_slice(&(max as u32 + 1).to_be_bytes());
            assert!(parse(&head, size + 1).is_none());
        }
        let name = b"\0\0\0\x03mkv";
        assert_eq!(request(false, Kind::Metadata as u32, name, 7).unwrap()[2], 3);
        assert!(request(false, Kind::Metadata as u32, &name[..6], 7).is_none());
        assert!(request(false, Kind::Metadata as u32, name, 6).is_none());
    }

    #[test]
    fn a_portable_probe_needs_an_id_and_size_and_only_timing_can_have_a_flag() {
        let mut data = [4i64.to_be_bytes(), MAXIMUM_INPUT_BYTES.to_be_bytes()].concat();
        let parse = |kind: Kind, bytes: &[u8]| request(true, kind as u32, bytes, bytes.len());
        for kind in [Kind::Timing, Kind::Metadata, Kind::Artwork] {
            assert_eq!(parse(kind, &data).unwrap()[..3], [4, MAXIMUM_INPUT_BYTES, 0]);
            assert!(parse(kind, &data[..15]).is_none());
        }
        data.push(1);
        assert_eq!(parse(Kind::Timing, &data).unwrap()[2], 1);
        assert!(parse(Kind::Metadata, &data).is_none());
        assert!(parse(Kind::Artwork, &data).is_none());
        data[16] = 0;
        assert!(parse(Kind::Timing, &data).is_none());
    }

    #[test]
    fn portable_supply_and_seek_keep_their_extra_bounds() {
        let mut supply = [1i64.to_be_bytes(), (MAXIMUM_INPUT_BYTES - 1).to_be_bytes()].concat();
        supply.extend([1, 0, 0, 0, 1]);
        let supply_at = |portable, bytes: &[u8]| request(portable, Kind::Supply as u32, bytes, 22);
        assert!(supply_at(true, &supply).is_some());
        supply[8..16].copy_from_slice(&MAXIMUM_INPUT_BYTES.to_be_bytes());
        assert!(supply_at(true, &supply).is_none());
        assert!(supply_at(false, &supply).is_some());

        let mut seek = [1i64.to_be_bytes(), crate::MAXIMUM_TIME_SECONDS.to_be_bytes()].concat();
        seek.extend(1i32.to_be_bytes());
        seek.extend((MAXIMUM_RELEASED_FRAMES as u32).to_be_bytes());
        for id in 1..=MAXIMUM_RELEASED_FRAMES {
            seek.extend((id as i64).to_be_bytes());
        }
        let seek_to = |portable, bytes: &[u8]| request(portable, Kind::Seek as u32, bytes, bytes.len());
        let fields = seek_to(true, &seek).unwrap();
        assert_eq!(fields[3], 16);
        assert_eq!(fields[19], 16);
        seek[8..16].copy_from_slice(&(crate::MAXIMUM_TIME_SECONDS + 1).to_be_bytes());
        assert!(seek_to(true, &seek).is_none());
        assert!(seek_to(false, &seek).is_some());
    }
}
