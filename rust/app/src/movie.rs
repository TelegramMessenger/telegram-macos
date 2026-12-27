use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use movie_file::{Sample, Track, TrackFormat, file_type, free_space, media_prefix, movie};
use std::sync::RwLock;

const NUMBER: usize = size_of::<i64>();
const LARGEST_TIME: i64 = u32::MAX as i64;

fn numbers<const COUNT: usize>(input: &[u8]) -> Option<&[[[u8; NUMBER]; COUNT]]> {
    let (numbers, []) = input.as_chunks::<NUMBER>() else {
        return None;
    };
    let (records, []) = numbers.as_chunks::<COUNT>() else {
        return None;
    };
    Some(records)
}

fn format(input: &[u8]) -> Option<TrackFormat> {
    let numbers = numbers::<1>(input)?
        .iter()
        .map(|&[number]| i64::from_ne_bytes(number));
    let numbers = numbers.collect::<Vec<_>>();
    let &[is_video, first, second, third, ref configuration @ ..] = numbers.as_slice() else {
        return None;
    };
    let configuration = configuration
        .iter()
        .map(|&byte| u8::try_from(byte).ok())
        .collect::<Option<Vec<_>>>()?;
    let make = if is_video == 0 {
        TrackFormat::aac
    } else {
        TrackFormat::h264
    };
    make(first, second, third, &configuration)
}

fn sample(record: &[[u8; NUMBER]; 8]) -> Option<(Sample, i64)> {
    let [
        decode_time,
        delay,
        size,
        position,
        is_keyframe,
        duration,
        0,
        0,
    ] = record.map(i64::from_ne_bytes)
    else {
        return None;
    };
    let (display_delay, size) = (delay.try_into().ok()?, size.try_into().ok()?);
    Some((
        Sample {
            decode_time,
            display_delay,
            size,
            position,
            is_keyframe: is_keyframe != 0,
        },
        duration,
    ))
}

pub fn track(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || format(input).map(|format| RwLock::new(Track::new(format))),
    )
}

pub fn is_format(_: u64, input: &[u8], _: &mut [u8]) -> bool {
    format(input).is_some()
}

pub fn add(id: u64, input: &[u8], _: &mut [u8]) -> bool {
    let Some((records, track)) = numbers(input).zip(find::<RwLock<Track>>(id)) else {
        return false;
    };
    let Ok(mut track) = track.write() else {
        return false;
    };
    let is_whole = records.iter().all(|record| sample(record).is_some());
    for (sample, duration) in records.iter().filter(|_| is_whole).filter_map(sample) {
        track.add(sample, duration);
    }
    is_whole
}

pub fn header(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let ids = numbers::<1>(input)?
            .iter()
            .map(|&[id]| u64::from_ne_bytes(id));
        let kept = ids.map(find::<RwLock<Track>>).collect::<Option<Vec<_>>>()?;
        let open = kept
            .iter()
            .map(|track| track.read().ok())
            .collect::<Option<Vec<_>>>()?;
        let tracks = open.iter().map(|track| &**track).collect::<Vec<_>>();
        let is_timed = tracks
            .iter()
            .all(|track| (0..=LARGEST_TIME).contains(&track.end_milliseconds()));
        is_timed.then(|| movie(&tracks))
    })
}

pub fn start(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| Some(file_type()))
}

pub fn media(count: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| count.try_into().ok().map(media_prefix))
}

pub fn space(size: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| size.try_into().ok().map(free_space))
}

#[cfg(test)]
mod tests {
    use super::*;

    const FORMAT: [i64; 5] = [1, 640, 360, 90000, 1];
    const PICTURE: [i64; 8] = [0, 0, 5, 48, 1, 3000, 0, 0];

    fn bytes(numbers: &[i64]) -> Vec<u8> {
        numbers
            .iter()
            .flat_map(|number| number.to_ne_bytes())
            .collect()
    }

    fn id(answer: LoomBridgeAnswer) -> Option<i64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    #[test]
    fn formats_that_are_cut_or_outside_a_byte_are_refused() {
        assert!(is_format(0, &bytes(&FORMAT), &mut []));
        assert!(!is_format(0, &bytes(&FORMAT)[1..], &mut []));
        assert!(!is_format(0, &bytes(&FORMAT[..3]), &mut []));
        assert!(!is_format(0, &[], &mut []));
        for byte in [-1, 0, 256, i64::MAX] {
            assert!(!is_format(0, &bytes(&[1, 640, 360, 90000, byte]), &mut []));
        }
    }

    #[test]
    fn a_part_is_added_whole_or_not_at_all() {
        let format = bytes(&FORMAT);
        let (track, expected) = (id(track(0, &format)).unwrap(), id(super::track(0, &format)));
        let expected = expected.unwrap();
        let (track_id, part) = (track as u64, bytes(&PICTURE));
        assert!(add(track_id, &part, &mut []));
        assert!(add(expected as u64, &part, &mut []));
        for (place, wrong) in [(1, 1 << 31), (2, -1 << 32), (7, 1)] {
            let mut second = PICTURE;
            second[place] = wrong;
            assert!(!add(track_id, &bytes(&[PICTURE, second].concat()), &mut []));
        }
        assert!(!add(track_id, &part[..63], &mut []));
        assert!(!add(u64::MAX, &part, &mut []));
        let made = [track, expected].map(|track| id(header(0, &bytes(&[track]))).unwrap() as u64);
        let [made, expected] = made.map(|id| find::<Vec<u8>>(id).unwrap());
        assert_eq!(made, expected);
    }

    #[test]
    fn a_header_needs_known_tracks_and_a_time_of_32_bits() {
        assert!(id(header(0, &bytes(&[0]))).is_none());
        assert!(id(header(0, &[1; 7])).is_none());
        for (duration, is_made) in [(1 << 40, false), (-90, false), (3000, true)] {
            let track = id(track(0, &bytes(&FORMAT))).unwrap();
            let part = bytes(&[0, 0, 5, 48, 1, duration, 0, 0]);
            assert!(add(track as u64, &part, &mut []));
            assert_eq!(id(header(0, &bytes(&[track]))).is_some(), is_made);
        }
    }
}
