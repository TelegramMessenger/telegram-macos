use crate::boxes::Boxes;
use crate::file::{Folder, VIDEO_CONFIG};
use movie_file::{Item, MovieWriter, Settings};
use std::fs;

const SILENT: Settings = Settings {
    width: 64,
    height: 48,
    timescale: 90000,
    frame_rate: 30.0,
    seconds: 0.0,
    grows: false,
    sound_rate: 48000,
    channels: 0,
    bit_rate: 96000,
};
const LOUD: Settings = Settings { channels: 2, ..SILENT };

fn configure(writer: &mut MovieWriter, profile: u8) {
    let mut configuration = VIDEO_CONFIG;
    configuration[1] = profile;
    assert!(writer.add(Item::Configuration(&configuration)));
}

fn picture(frame: i64) -> Item<'static> {
    Item::Picture { time: frame * 3000, is_keyframe: frame == 0, data: &[7; 6][..5 + (frame % 2) as usize] }
}

fn sound(index: i64, until: i64) -> Item<'static> {
    Item::Sound { time: index * 1024 - 1024, until, data: &[0x21; 3][..2 + (index % 2) as usize] }
}

fn film(settings: Settings, fill: impl FnOnce(&mut MovieWriter), end: i64) -> Option<Vec<u8>> {
    let folder = Folder::new();
    let path = folder.path("film.mp4");
    let mut writer = MovieWriter::new(path.clone(), settings);
    fill(&mut writer);
    let is_finished = writer.finish(end, None);
    drop(writer);
    assert_eq!(folder.names().len(), usize::from(is_finished));
    is_finished.then(|| fs::read(&path).unwrap())
}

#[test]
fn test_reordered_pictures_get_their_times_and_the_last_one_lasts_until_the_end() {
    for (profile, order, decoded) in [
        (100, vec![0, 3, 1, 2, 4, 5], vec![-2, -1, 0, 1, 2, 3]),
        (100, (0..20).collect(), (-2..18).collect()),
        (66, (0..20).collect(), (0..20).collect()),
    ] {
        let fill = |writer: &mut MovieWriter| {
            configure(writer, profile);
            assert!(order.iter().all(|&frame| writer.add(picture(frame))));
        };
        let count = order.len() as i64;
        let bytes = film(SILENT, fill, (count + 4) * 3000).unwrap();
        let track = &Boxes::new(&bytes).tracks()[0];
        let samples = track.samples();
        let times: Vec<_> = samples.iter().map(|sample| (sample.2 + decoded[0] * 3000, sample.3)).collect();
        let expected: Vec<_> = order.iter().zip(&decoded).map(|(shown, at)| (at * 3000, (shown - at) * 3000)).collect();
        assert_eq!(times, expected);
        let length: usize = track.table("elst", 3, 8).iter().map(|edit| edit[0]).sum();
        assert_eq!(length as i64, (count + 4) * 1000 / 30);
    }
}

#[test]
fn test_the_file_opens_after_sixteen_pictures_with_room_for_its_header() {
    let folder = Folder::new();
    for (settings, header) in [
        (SILENT, 32 + 65536 + 16 + 293),
        (Settings { seconds: 60.0, grows: true, ..LOUD }, 0),
        (Settings { seconds: f64::INFINITY, ..SILENT }, 32 + 65536 + 16 + 293),
    ] {
        let path = folder.path("film.mp4");
        let mut writer = MovieWriter::new(path.clone(), settings);
        configure(&mut writer, 100);
        for frame in 0..16 {
            assert!(writer.sizes().is_none() && !path.exists());
            assert!(writer.add(picture(frame)));
        }
        let (written, size) = writer.sizes().unwrap();
        assert_eq!((written, fs::metadata(&path).unwrap().len() as i64), (size, size));
        assert!(header == 0 || size == header, "{size}");
        assert!(header != 0 || size > 400_000, "{size}");
    }
    assert!(folder.names().is_empty());
}

#[test]
fn test_sound_ends_with_the_shorter_of_the_film_and_the_sound() {
    let pictures = 20;
    for (end, lengths) in [(2000, [1024, 1024, 976]), (2048, [1024, 1024, 1024]), (1, [1024, 1, 0])] {
        let fill = |writer: &mut MovieWriter| {
            configure(writer, 100);
            assert!((0..6).all(|index| writer.add(sound(index, i64::MIN))));
            assert!((0..pictures).all(|frame| writer.add(picture(frame))));
            assert!(writer.add(Item::SoundEnd { time: end }));
        };
        let bytes = film(LOUD, fill, pictures * 3000).unwrap();
        let durations = Boxes::new(&bytes).tracks()[1].table("stts", 2, 8);
        let durations: Vec<_> = durations.iter().flat_map(|row| vec![row[1]; row[0]]).collect();
        assert_eq!(durations, lengths.into_iter().filter(|&length| length > 0).collect::<Vec<_>>());
    }
}

#[test]
fn test_shown_sound_is_written_and_the_last_three_packets_wait_for_the_end() {
    for (until, count) in [(i64::MAX, 7), (1024, 2), (1023, 1), (-1, 0)] {
        let fill = |writer: &mut MovieWriter| {
            configure(writer, 100);
            assert!((0..20).all(|frame| writer.add(picture(frame))));
            assert!((0..10).all(|index| writer.add(sound(index, until))));
        };
        let bytes = film(LOUD, fill, 60000).unwrap();
        let sounds = Boxes::new(&bytes).tracks().get(1).map_or(vec![], |track| track.table("stts", 2, 8));
        assert_eq!(sounds.iter().map(|row| row[0]).sum::<usize>(), count, "{until}");
    }
}

#[test]
fn test_a_film_without_pictures_or_their_format_fails() {
    assert!(film(SILENT, |_| {}, 3000).is_none());
    assert!(film(SILENT, |writer| configure(writer, 100), 3000).is_none());
    assert!(film(SILENT, |writer| assert!(writer.add(picture(0))), 3000).is_none());
    assert!(film(Settings { channels: 3, ..SILENT }, |writer| configure(writer, 100), 3000).is_none());
    assert!(
        film(SILENT, |writer| assert!((0..16).all(|frame| writer.add(picture(frame)) == (frame < 15))), 48000)
            .is_none()
    );
}

#[test]
fn test_nothing_is_added_after_a_failure_or_the_end() {
    let folder = Folder::new();
    let mut writer = MovieWriter::new(folder.path("film.mp4"), SILENT);
    configure(&mut writer, 100);
    assert!((0..16).all(|frame| writer.add(picture(frame))));
    assert!(writer.finish(48000, Some(&folder.path("saved.mp4"))));
    assert!(!writer.add(picture(17)));
    assert!(!writer.finish(60000, None));
    drop(writer);
    assert_eq!(folder.names(), ["saved.mp4"]);
}
