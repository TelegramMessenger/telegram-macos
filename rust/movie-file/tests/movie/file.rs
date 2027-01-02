use crate::boxes::Boxes;
use movie_file::{self, MovieFile, TrackFormat};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

pub const VIDEO_CONFIG: [u8; 21] =
    [1, 0x64, 0, 0x1f, 0xff, 0xe1, 0, 4, 0x67, 0x64, 0, 1, 0xac, 0xb2, 1, 0, 4, 0x68, 0xeb, 0xec, 0xb2];
pub const AUDIO_CONFIG: [u8; 2] = [0x12, 0x10];
const RESERVED: i64 = 65536;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stream {
    Video,
    Audio,
}

#[derive(Clone, Copy, Debug)]
pub struct Packet {
    pub stream: Stream,
    pub shown: i64,
    pub decoded: i64,
    pub duration: i64,
    pub is_keyframe: bool,
    pub size: i32,
}

impl Packet {
    fn content(&self) -> Vec<u8> {
        (0..i64::from(self.size)).map(|index| self.decoded.wrapping_add(index) as u8).collect()
    }
}

pub fn picture(frame: i64, decoded_at: i64, duration: i64, is_keyframe: bool, size: i32) -> Packet {
    let (shown, decoded) = (frame * duration, decoded_at * duration);
    Packet { stream: Stream::Video, shown, decoded, duration, is_keyframe, size }
}

pub fn sound(index: i64, duration: i64, size: i32) -> Packet {
    let time = index * 1024 - 2112;
    Packet { stream: Stream::Audio, shown: time, decoded: time, duration, is_keyframe: true, size }
}

pub fn reordered_export() -> Vec<Packet> {
    let order = [0, 3, 1, 2, 6, 4, 5, 7, 8, 11, 9, 10];
    let pictures = order
        .into_iter()
        .zip(-1..)
        .map(|(frame, slot)| picture(frame, slot, 3000, frame % 7 == 0, 900 + frame as i32 * 10));
    let sounds = (0..19).map(|index| sound(index, if index < 18 { 1024 } else { 320 }, 180 + (index % 4) as i32));
    pictures.chain(sounds).collect()
}

pub struct Folder(PathBuf);

impl Folder {
    pub fn new() -> Self {
        static COUNT: AtomicUsize = AtomicUsize::new(0);
        let number = COUNT.fetch_add(1, Ordering::Relaxed);
        let folder = std::env::temp_dir().join(format!("movie-file-{}-{number}", std::process::id()));
        fs::create_dir_all(&folder).unwrap();
        Self(folder)
    }

    pub fn path(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }

    pub fn names(&self) -> Vec<String> {
        let mut names: Vec<_> =
            fs::read_dir(&self.0).unwrap().map(|entry| entry.unwrap().file_name().into_string().unwrap()).collect();
        names.sort();
        names
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn create(path: &Path, reserved: i64, has_audio: bool) -> Option<MovieFile> {
    let audio = has_audio.then(|| TrackFormat::aac(44100, 2, 64000, &AUDIO_CONFIG).unwrap());
    MovieFile::create(path, reserved, TrackFormat::h264(640, 360, 90000, &VIDEO_CONFIG).unwrap(), audio)
}

fn write(packet: &Packet, file: &mut MovieFile) -> bool {
    let &Packet { stream, shown, decoded, duration, is_keyframe, .. } = packet;
    let data = packet.content();
    let packet = movie_file::Packet { data: &data, time: shown, decode_time: decoded, duration, is_keyframe };
    if stream == Stream::Video { file.add_picture(&packet) } else { file.add_sound(&packet) }
}

fn export_with(reserved: i64, packets: &[Packet]) -> Option<Vec<u8>> {
    let (folder, has_audio) = (Folder::new(), packets.iter().any(|packet| packet.stream == Stream::Audio));
    let path = folder.path("film.mp4");
    let mut file = create(&path, reserved, has_audio)?;
    assert!(packets.iter().all(|packet| write(packet, &mut file)));
    file.finish(None).then(|| fs::read(&path).unwrap())
}

pub fn export(packets: &[Packet]) -> Vec<u8> {
    export_with(RESERVED, packets).unwrap()
}

fn assert_samples(bytes: &[u8], packets: &[Packet]) {
    let tracks = Boxes::new(bytes).tracks();
    assert_eq!(tracks.len(), 2);
    for (track, stream) in tracks.iter().zip([Stream::Video, Stream::Audio]) {
        let packets: Vec<_> = packets.iter().filter(|packet| packet.stream == stream).collect();
        let samples = track.samples();
        assert_eq!(samples.len(), packets.len());
        for ((position, size, decoded, delay), packet) in samples.into_iter().zip(&packets) {
            assert_eq!(bytes[position..position + size], packet.content());
            assert_eq!((decoded, delay), (packet.decoded - packets[0].decoded, packet.shown - packet.decoded));
        }
    }
}

#[test]
fn test_every_sample_is_found_through_the_tables() {
    assert_samples(&export(&reordered_export()), &reordered_export());
}

#[test]
fn test_a_header_that_does_not_fit_goes_to_the_end() {
    let packets = reordered_export();
    let size = Boxes::new(&export(&packets)).size("moov") as i64;
    let (fitting, ending) = (["ftyp", "moov", "free", "free", "mdat"], ["ftyp", "free", "free", "mdat", "moov"]);
    for (reserved, names) in [(size + 8, fitting), (size + 7, ending), (size, ending), (64, ending), (8, ending)] {
        let bytes = export_with(reserved, &packets).unwrap();
        assert_eq!(Boxes::new(&bytes).names(), names, "{reserved}");
        assert_samples(&bytes, &packets);
    }
    for reserved in [7, 0, -1, 1 << 31] {
        assert!(export_with(reserved, &packets).is_none(), "{reserved}");
    }
}

#[test]
fn test_times_that_no_player_can_follow_fail() {
    let folder = Folder::new();
    let video = |shown, decoded, duration| Packet {
        stream: Stream::Video,
        shown,
        decoded,
        duration,
        is_keyframe: false,
        size: 10,
    };
    let far = 3000 + (1 << 31);
    for refused in [
        video(3000, 3000, 3000),
        video(2999, 2999, 3000),
        video(5999, 6000, 3000),
        video(far, far, 3000),
        video(far + 3000, 6000, 3000),
        video(i64::MAX, i64::MAX, 3000),
        video(i64::MAX, i64::MIN, 3000),
        video(6000, 6000, i64::MAX),
    ] {
        let mut file = create(&folder.path("film.mp4"), RESERVED, false).unwrap();
        assert!(write(&video(3000, 3000, 3000), &mut file));
        assert!(!write(&refused, &mut file), "{refused:?}");
        assert!(!write(&video(9000, 9000, 3000), &mut file));
        assert!(!file.finish(None));
        drop(file);
        assert!(folder.names().is_empty());
    }
}

#[test]
fn test_a_track_that_ends_before_the_start_fails() {
    assert!(export_with(RESERVED, &[picture(0, 0, 3000, true, 10), sound(0, 1024, 10)]).is_none());
}

#[test]
fn test_sound_without_its_track_fails() {
    let folder = Folder::new();
    assert!(!write(&sound(3, 1024, 10), &mut create(&folder.path("film.mp4"), RESERVED, false).unwrap()));
}

#[test]
fn test_reported_bytes_are_written_and_never_change() {
    let folder = Folder::new();
    let path = folder.path("film.mp4");
    let mut file = create(&path, RESERVED, false).unwrap();
    let start = file.header_size() as usize;
    assert_eq!((start, file.written_size()), (32 + 65536 + 16, file.header_size()));
    let packets: Vec<_> = (0..200).map(|frame| picture(frame, frame, 3000, frame == 0, 5000 + frame as i32)).collect();
    let mut reported: Vec<Vec<u8>> = Vec::new();
    for packet in &packets {
        let size = file.written_size();
        assert!(write(packet, &mut file));
        if file.written_size() > size {
            reported.push(fs::read(&path).unwrap());
            assert_eq!(reported.last().unwrap().len() as i64, file.written_size());
        }
    }
    assert!(reported.len() > 5);
    assert!(file.finish(None));
    let bytes = fs::read(&path).unwrap();
    assert_eq!(bytes.len() as i64, file.written_size());
    assert!(reported.iter().all(|reported| bytes[start..].starts_with(&reported[start..])));
    assert_eq!(bytes[start..], packets.iter().flat_map(Packet::content).collect::<Vec<_>>());
}

#[test]
fn test_a_finished_file_moves_into_place_and_an_unfinished_one_goes_away() {
    let folder = Folder::new();
    let (path, destination) = (folder.path("film.mp4"), folder.path("saved.mp4"));
    fs::write(&destination, [1, 2, 3]).unwrap();
    let mut file = create(&path, RESERVED, false).unwrap();
    assert!(write(&picture(0, 0, 3000, true, 10), &mut file));
    assert_eq!(folder.names(), ["film.mp4", "saved.mp4"]);
    drop(file);
    assert_eq!(folder.names(), ["saved.mp4"]);
    let mut file = create(&path, RESERVED, false).unwrap();
    assert!(write(&picture(0, 0, 3000, true, 10), &mut file));
    assert!(file.finish(Some(&destination)));
    assert!(!file.finish(None));
    drop(file);
    assert_eq!(folder.names(), ["saved.mp4"]);
    assert_eq!(Boxes::new(&fs::read(&destination).unwrap()).names(), ["ftyp", "moov", "free", "free", "mdat"]);
}

#[test]
fn test_another_file_at_the_path_stays() {
    let folder = Folder::new();
    let (path, destination) = (folder.path("film.mp4"), folder.path("saved.mp4"));
    for finishes in [true, false] {
        let mut file = create(&path, RESERVED, false).unwrap();
        assert!(write(&picture(0, 0, 3000, true, 10), &mut file));
        fs::remove_file(&path).unwrap();
        fs::write(&path, [1, 2, 3]).unwrap();
        assert!(!finishes || !file.finish(Some(&destination)));
        drop(file);
        assert_eq!(folder.names(), ["film.mp4"]);
        assert_eq!(fs::read(&path).unwrap(), [1, 2, 3]);
    }
}

#[test]
fn test_a_path_that_cannot_be_opened_is_refused() {
    let folder = Folder::new();
    assert!(create(&folder.path("nowhere/film.mp4"), RESERVED, false).is_none());
    assert!(create(&folder.0, RESERVED, false).is_none());
}

#[cfg(target_os = "linux")]
#[test]
fn test_other_programs_do_not_get_the_open_file() {
    let folder = Folder::new();
    let path = folder.path("film.mp4");
    let _file = create(&path, RESERVED, false).unwrap();
    let open = fs::read_dir("/proc/self/fd")
        .unwrap()
        .flatten()
        .find(|entry| fs::read_link(entry.path()).is_ok_and(|link| link == path));
    let number = open.unwrap().file_name().into_string().unwrap();
    let info = fs::read_to_string(format!("/proc/self/fdinfo/{number}")).unwrap();
    let flags = info.lines().find_map(|line| line.strip_prefix("flags:")).unwrap();
    assert_ne!(i64::from_str_radix(flags.trim(), 8).unwrap() & 0o2_000_000, 0);
}

#[cfg(target_os = "linux")]
#[test]
fn test_a_full_disk_is_refused() {
    let folder = Folder::new();
    let path = folder.path("film.mp4");
    std::os::unix::fs::symlink("/dev/full", &path).unwrap();
    assert!(create(&path, RESERVED, false).is_none());
    assert_eq!(folder.names(), ["film.mp4"]);
}

#[test]
fn test_a_second_finish_keeps_the_file_the_first_one_saved() {
    let folder = Folder::new();
    let path = folder.path("film.mp4");
    let mut file = create(&path, RESERVED, false).unwrap();
    assert!(write(&picture(0, 0, 3000, true, 10), &mut file));
    assert!(file.finish(None));
    assert!(!file.finish(None));
    drop(file);
    assert_eq!(folder.names(), ["film.mp4"]);
    assert_eq!(Boxes::new(&fs::read(&path).unwrap()).names(), ["ftyp", "moov", "free", "free", "mdat"]);
}

#[test]
fn test_a_time_far_below_the_last_one_is_refused_without_overflow() {
    let folder = Folder::new();
    let video = |time| Packet {
        stream: Stream::Video,
        shown: time,
        decoded: time,
        duration: 3000,
        is_keyframe: false,
        size: 10,
    };
    for far in [i64::MIN, i64::MIN + 1000, -(1 << 62)] {
        let mut file = create(&folder.path("film.mp4"), RESERVED, false).unwrap();
        assert!(write(&video(3000), &mut file));
        assert!(!write(&video(far), &mut file), "{far}");
        assert!(!file.finish(None));
        drop(file);
        assert!(folder.names().is_empty());
    }
}
