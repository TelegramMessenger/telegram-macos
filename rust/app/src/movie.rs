use loom_bridge::{LoomBridgeAnswer, find, keep};
use movie_file::{Item, MovieWriter, Settings};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

const CONFIGURATION: u8 = 0;
const PICTURE: u8 = 1;
const KEY_PICTURE: u8 = 2;
const SOUND: u8 = 3;
const SOUND_END: u8 = 4;
const MOVIE_END: u8 = 5;

enum Record<'a> {
    Item(Item<'a>),
    End { time: i64, destination: &'a str },
}

fn numbers<'a, const COUNT: usize>(input: &mut &'a [u8]) -> Option<[i64; COUNT]> {
    let mut numbers = [0; COUNT];
    for number in &mut numbers {
        let (word, rest) = input.split_first_chunk()?;
        (*number, *input) = (i64::from_le_bytes(*word), rest);
    }
    Some(numbers)
}

fn record<'a>(input: &mut &'a [u8]) -> Option<Record<'a>> {
    let (&kind, rest) = input.split_first()?;
    *input = rest;
    let [time, until, size] = numbers(input)?;
    let (data, rest) = input.split_at_checked(size.try_into().ok()?)?;
    *input = rest;
    Some(Record::Item(match kind {
        CONFIGURATION => Item::Configuration(data),
        PICTURE | KEY_PICTURE => Item::Picture {
            time,
            is_keyframe: kind == KEY_PICTURE,
            data,
        },
        SOUND => Item::Sound { time, until, data },
        SOUND_END => Item::SoundEnd { time },
        MOVIE_END if input.is_empty() => {
            let destination = std::str::from_utf8(data).ok()?;
            return Some(Record::End { time, destination });
        }
        _ => return None,
    }))
}

fn writer(mut input: &[u8]) -> Option<MovieWriter> {
    let [
        width,
        height,
        timescale,
        sound_rate,
        channels,
        bit_rate,
        grows,
    ] = numbers(&mut input)?;
    let [frame_rate, seconds] =
        numbers(&mut input)?.map(|bits| f64::from_bits(bits.cast_unsigned()));
    let timescale = timescale.try_into().ok()?;
    let grows = grows != 0;
    let settings = Settings {
        width,
        height,
        timescale,
        frame_rate,
        seconds,
        grows,
        sound_rate,
        channels,
        bit_rate,
    };
    let path = std::str::from_utf8(input).ok()?;
    Some(MovieWriter::new(PathBuf::from(path), settings))
}

fn change(id: u64, output: &mut [u8], work: impl FnOnce(&mut MovieWriter) -> Option<bool>) -> bool {
    let Some(kept) = find::<Mutex<MovieWriter>>(id) else {
        return false;
    };
    let Ok(mut writer) = kept.lock() else {
        return false;
    };
    let is_done = work(&mut writer) == Some(true);
    let (written, header) = writer.sizes().unwrap_or_default();
    for (place, size) in output.chunks_exact_mut(8).zip([written, header]) {
        place.copy_from_slice(&size.to_le_bytes());
    }
    is_done
}

pub fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || writer(input).map(Mutex::new))
}

pub fn add(id: u64, mut input: &[u8], output: &mut [u8]) -> bool {
    change(id, output, |writer| {
        while !input.is_empty() {
            let is_taken = match record(&mut input)? {
                Record::Item(item) => writer.add(item),
                Record::End { time, destination } => {
                    writer.finish(time, (!destination.is_empty()).then(|| Path::new(destination)))
                }
            };
            if !is_taken {
                return Some(false);
            }
        }
        Some(true)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::loom_bridge_free;
    use std::fs;

    const DECODER: [u8; 15] = [
        1, 0x64, 0, 0x1f, 0xff, 0xe1, 0, 1, 0x67, 1, 0, 1, 0x68, 0, 0,
    ];

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| answer.state == 0)
    }

    fn settings(path: &Path) -> Vec<u8> {
        let whole = [640, 360, 90000, 48000, 2, 96000, 0].map(i64::to_le_bytes);
        let broken = [30.0, 1.0].map(f64::to_le_bytes);
        [
            whole.concat(),
            broken.concat(),
            path.to_str().unwrap().into(),
        ]
        .concat()
    }

    fn record(kind: u8, time: i64, until: i64, data: &[u8]) -> Vec<u8> {
        let numbers = [time, until, data.len() as i64]
            .map(i64::to_le_bytes)
            .concat();
        [vec![kind], numbers, data.to_vec()].concat()
    }

    fn part(frames: std::ops::Range<i64>) -> Vec<u8> {
        let kind = |frame| if frame == 0 { KEY_PICTURE } else { PICTURE };
        frames
            .flat_map(|frame| record(kind(frame), frame * 3000, 0, &[7; 5]))
            .collect()
    }

    fn folder(name: &str) -> PathBuf {
        let folder = std::env::temp_dir().join(format!("movie-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&folder);
        fs::create_dir_all(&folder).unwrap();
        folder
    }

    fn sizes(output: &[u8; 16]) -> [i64; 2] {
        numbers(&mut output.as_slice()).unwrap()
    }

    #[test]
    fn a_film_comes_in_parts_and_moves_into_place() {
        let folder = folder("parts");
        let (path, saved) = (folder.join("film.mp4"), folder.join("saved.mp4"));
        let film = id(open(0, &settings(&path))).unwrap();
        let mut output = [1; 16];
        let sound = [record(SOUND, 0, 0, &[3; 9]), record(SOUND_END, 500, 0, &[])].concat();
        let first = [record(CONFIGURATION, 0, 0, &DECODER), part(0..15), sound].concat();
        assert!(add(film, &first, &mut output) && !path.exists());
        assert_eq!(sizes(&output), [0, 0]);
        assert!(add(film, &part(15..20), &mut output) && path.exists());
        let [written, header] = sizes(&output);
        assert!(written == header && header > 65536);
        let end = record(MOVIE_END, 60000, 0, saved.to_str().unwrap().as_bytes());
        for wrong in [[&end[..], &end].concat(), record(MOVIE_END, 60000, 0, &[0xff])] {
            assert!(!add(film, &wrong, &mut output) && path.exists() && !saved.exists());
        }
        assert!(add(film, &end, &mut output) && !path.exists());
        assert_eq!(sizes(&output), [header + 20 * 5 + 9, header]);
        assert!(!add(film, &part(20..21), &mut output) && !add(film, &end, &mut output));
        assert!(loom_bridge_free(film));
        assert_eq!(fs::read(&saved).unwrap().len() as i64, header + 20 * 5 + 9);
        fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn a_film_that_is_let_go_leaves_no_file() {
        let folder = folder("gone");
        let path = folder.join("film.mp4");
        let film = id(open(0, &settings(&path))).unwrap();
        assert!(add(
            film,
            &[record(CONFIGURATION, 0, 0, &DECODER), part(0..16)].concat(),
            &mut [0; 16]
        ));
        assert!(path.exists() && loom_bridge_free(film) && !path.exists());
        assert!(!add(film, &part(16..17), &mut [0; 16]));
        fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn broken_parts_are_refused() {
        let path = std::env::temp_dir().join("movie-never-opened.mp4");
        let given = settings(&path);
        for length in [0, 8, 71] {
            assert!(id(open(0, &given[..length])).is_none());
        }
        assert!(id(open(0, &[&given[..72], &[0xff]].concat())).is_none());
        let whole = record(PICTURE, 0, 0, &[7; 5]);
        let size = |size: i64| [&whole[..17], &size.to_le_bytes(), &whole[25..]].concat();
        for wrong in [
            whole[..29].to_vec(),
            whole[..1].to_vec(),
            size(-1),
            size(6),
            size(i64::MAX),
            record(9, 0, 0, &[]),
            [record(MOVIE_END, 0, 0, &[]), whole.clone()].concat(),
        ] {
            let film = id(open(0, &given)).unwrap();
            assert!(add(film, &whole, &mut [0; 16]));
            assert!(!add(film, &wrong, &mut [0; 16]));
            assert!(loom_bridge_free(film));
        }
        assert!(!path.exists());
    }
}
