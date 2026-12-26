use movie_file::{Sample, Track, TrackFormat, file_type, free_space, media_prefix, movie};
use std::ops::Range;

const VIDEO_CONFIG: [u8; 21] =
    [1, 0x64, 0, 0x1f, 0xff, 0xe1, 0, 4, 0x67, 0x64, 0, 1, 0xac, 0xb2, 1, 0, 4, 0x68, 0xeb, 0xec, 0xb2];
const AUDIO_CONFIG: [u8; 2] = [0x12, 0x10];
const HEADER_SIZE: i64 = 32 + 65536 + 16;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Stream {
    Video,
    Audio,
}

#[derive(Clone, Copy)]
struct Packet {
    stream: Stream,
    shown: i64,
    decoded: i64,
    duration: i64,
    is_keyframe: bool,
    size: i32,
}

fn picture(frame: i64, decoded_at: i64, duration: i64, is_keyframe: bool, size: i32) -> Packet {
    Packet {
        stream: Stream::Video,
        shown: frame * duration,
        decoded: decoded_at * duration,
        duration,
        is_keyframe,
        size,
    }
}

fn sound(index: i64, duration: i64, size: i32) -> Packet {
    let time = index * 1024 - 2112;
    Packet { stream: Stream::Audio, shown: time, decoded: time, duration, is_keyframe: true, size }
}

fn reordered_export() -> Vec<Packet> {
    let order = [0, 3, 1, 2, 6, 4, 5, 7, 8, 11, 9, 10];
    let mut packets: Vec<Packet> = order
        .iter()
        .enumerate()
        .map(|(i, &frame)| picture(frame, i as i64 - 1, 3000, frame % 7 == 0, 900 + frame as i32 * 10))
        .collect();
    for i in 0..19 {
        packets.push(sound(i, if i < 18 { 1024 } else { 320 }, 180 + (i % 4) as i32));
    }
    packets
}

fn export_movie(packets: &[Packet]) -> Vec<u8> {
    let has_audio = packets.iter().any(|p| p.stream == Stream::Audio);
    let mut tracks = vec![Track::new(TrackFormat::h264(640, 360, 90000, &VIDEO_CONFIG).unwrap())];
    if has_audio {
        tracks.push(Track::new(TrackFormat::aac(44100, 2, 64000, &AUDIO_CONFIG).unwrap()));
    }
    let mut waiting: Vec<Vec<Packet>> = vec![Vec::new(); tracks.len()];
    let mut chunk_end = 0.5_f64;
    let mut position = HEADER_SIZE;
    let time_of = |p: &Packet, idx: usize, tracks: &[Track]| {
        p.decoded as f64 * (1.0 / f64::from(tracks[idx].format().timescale()))
    };
    let drain =
        |waiting: &mut [Vec<Packet>], tracks: &mut [Track], chunk_end: &mut f64, position: &mut i64, is_last: bool| {
            loop {
                let mut oldest: Option<f64> = None;
                let mut newest: Option<f64> = None;
                let mut last_count = 0usize;
                let mut all_past = true;
                for (idx, q) in waiting.iter().enumerate() {
                    if let Some(first) = q.first() {
                        let t = time_of(first, idx, tracks);
                        oldest = Some(oldest.map_or(t, |o| o.min(t)));
                    }
                    if let Some(last) = q.last() {
                        let t = time_of(last, idx, tracks);
                        newest = Some(newest.map_or(t, |n| n.max(t)));
                        last_count += 1;
                        if t < *chunk_end {
                            all_past = false;
                        }
                    }
                }
                let (Some(oldest), Some(newest)) = (oldest, newest) else { break };
                let is_complete = last_count == tracks.len() && all_past;
                if !(is_complete || is_last || newest - oldest >= 10.0) {
                    break;
                }
                if oldest >= *chunk_end {
                    *chunk_end += ((oldest - *chunk_end) / 0.5).ceil() * 0.5;
                    if oldest >= *chunk_end {
                        *chunk_end += 0.5;
                    }
                }
                for idx in 0..tracks.len() {
                    let count = waiting[idx]
                        .iter()
                        .position(|p| time_of(p, idx, tracks) >= *chunk_end)
                        .unwrap_or(waiting[idx].len());
                    for p in waiting[idx].drain(..count) {
                        if p.size > 0 {
                            tracks[idx].add(
                                Sample {
                                    decode_time: p.decoded,
                                    display_delay: (p.shown - p.decoded) as i32,
                                    size: p.size,
                                    position: *position,
                                    is_keyframe: p.is_keyframe,
                                },
                                p.duration.max(0),
                            );
                            *position += i64::from(p.size);
                        }
                    }
                }
                *chunk_end += 0.5;
            }
        };
    for &p in packets {
        let idx = if p.stream == Stream::Video { 0 } else { 1 };
        waiting[idx].push(p);
        drain(&mut waiting, &mut tracks, &mut chunk_end, &mut position, false);
    }
    drain(&mut waiting, &mut tracks, &mut chunk_end, &mut position, true);
    movie(&tracks)
}

fn decode_base64(input: &str) -> Vec<u8> {
    let mut vals = Vec::with_capacity(input.len());
    for b in input.bytes() {
        let v = match b {
            b'A'..=b'Z' => b - b'A',
            b'a'..=b'z' => b - b'a' + 26,
            b'0'..=b'9' => b - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' => 64,
            _ => continue,
        };
        vals.push(v);
    }
    let mut out = Vec::with_capacity(vals.len() * 3 / 4);
    for chunk in vals.chunks_exact(4) {
        let (a, b, c, d) = (chunk[0], chunk[1], chunk[2], chunk[3]);
        out.push((a << 2) | (b >> 4));
        if c != 64 {
            out.push((b << 4) | (c >> 2));
        }
        if d != 64 {
            out.push((c << 6) | d);
        }
    }
    out
}

struct Boxes<'a> {
    bytes: &'a [u8],
    entries: Vec<(String, Range<usize>)>,
}

impl<'a> Boxes<'a> {
    fn new(bytes: &'a [u8], range: Option<Range<usize>>) -> Self {
        let mut this = Self { bytes, entries: Vec::new() };
        let deep = range.is_some();
        this.read(range.unwrap_or(0..bytes.len()), deep);
        this
    }

    fn read(&mut self, range: Range<usize>, deep: bool) {
        let mut start = range.start;
        while start + 8 <= range.end {
            let size = self.number(start);
            if size < 8 || start + size > range.end {
                return;
            }
            let name = String::from_utf8_lossy(&self.bytes[start + 4..start + 8]).into_owned();
            let body = start + 8..start + size;
            self.entries.push((name.clone(), body.clone()));
            if deep && matches!(name.as_str(), "trak" | "mdia" | "minf" | "stbl" | "edts") {
                self.read(body, true);
            }
            start += size;
        }
    }

    fn number(&self, start: usize) -> usize {
        u32::from_be_bytes([self.bytes[start], self.bytes[start + 1], self.bytes[start + 2], self.bytes[start + 3]])
            as usize
    }

    fn range(&self, name: &str) -> Option<Range<usize>> {
        self.entries.iter().find(|(n, _)| n == name).map(|(_, r)| r.clone())
    }

    fn size(&self, name: &str) -> usize {
        self.range(name).map_or(0, |r| r.len() + 8)
    }

    fn body(&self, name: &str) -> Vec<u8> {
        self.range(name).map_or_else(Vec::new, |r| self.bytes[r].to_vec())
    }

    fn tracks(&self) -> Vec<Boxes<'a>> {
        let Some(moov) = self.range("moov") else { return Vec::new() };
        Boxes::new(self.bytes, Some(moov))
            .entries
            .into_iter()
            .filter(|(n, _)| n == "trak")
            .map(|(_, r)| Boxes::new(self.bytes, Some(r)))
            .collect()
    }

    fn table(&self, name: &str, width: usize, header_size: usize) -> Vec<Vec<usize>> {
        let Some(range) = self.range(name) else { return Vec::new() };
        (range.start + header_size..range.end)
            .step_by(width * 4)
            .map(|row| (0..width).map(|i| self.number(row + i * 4)).collect())
            .collect()
    }

    fn samples(&self) -> Vec<(usize, usize, i64, i64)> {
        let sizes: Vec<usize> = self.table("stsz", 1, 12).into_iter().map(|r| r[0]).collect();
        let durations: Vec<i64> =
            self.table("stts", 2, 8).into_iter().flat_map(|r| std::iter::repeat_n(r[1] as i64, r[0])).collect();
        let delays: Vec<i64> =
            self.table("ctts", 2, 8).into_iter().flat_map(|r| std::iter::repeat_n(r[1] as i64, r[0])).collect();
        let offsets: Vec<usize> = self.table("stco", 1, 8).into_iter().map(|r| r[0]).collect();
        let groups = self.table("stsc", 3, 8);
        let mut samples = Vec::new();
        let mut decoded = 0i64;
        for (chunk, offset) in offsets.into_iter().enumerate() {
            let mut position = offset;
            let count = groups.iter().rfind(|g| g[0] <= chunk + 1).unwrap()[1];
            for _ in 0..count {
                let index = samples.len();
                samples.push((position, sizes[index], decoded, if delays.is_empty() { 0 } else { delays[index] }));
                position += sizes[index];
                decoded += durations[index];
            }
        }
        assert_eq!(samples.len(), sizes.len());
        samples
    }
}

#[test]
fn test_reordered_pictures_and_primed_sound_get_the_header_of_ffmpeg() {
    let expected = decode_base64(
        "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",
    );
    assert_eq!(export_movie(&reordered_export()), expected);
}

#[test]
fn test_pictures_that_start_late_get_the_header_of_ffmpeg() {
    let expected = decode_base64(
        "AAACvG1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAAACWAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAA\
         AAAAAAAAAAAAAAIAAAJIdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAAACWAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAKA\
         AAABaAAAAAAAMGVkdHMAAAAoZWxzdAAAAAAAAAACAAAAQv////8AAQAAAAAAVAAAAAAAAQAAAAABtG1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAABX5AAAB1MVcQAAAAAAC1oZGxyAAAA\
         AAAAAAB2aWRlAAAAAAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAV9taW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAEfc3Ri\
         bAAAAJdzdHNkAAAAAAAAAAEAAACHYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAKAAWgASAAAAEgAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj//wAA\
         AB1hdmNDAWQAH//hAARnZAABrLIBAARo6+yyAAAAFGJ0cnQAAAAAAAA4QAAAOEAAAAAoc3R0cwAAAAAAAAADAAAAAQAADBwAAAABAAALVAAAAAEAAAXcAAAAFHN0c3MAAAAAAAAAAQAA\
         AAEAAAAcc3RzYwAAAAAAAAABAAAAAQAAAAMAAAABAAAAFHN0c3oAAAAAAAAAMgAAAAMAAAAUc3RjbwAAAAAAAAABAAEAMA==",
    );
    let packets = [
        Packet { stream: Stream::Video, shown: 6000, decoded: 6000, duration: 3000, is_keyframe: true, size: 50 },
        Packet { stream: Stream::Video, shown: 9100, decoded: 9100, duration: 3000, is_keyframe: false, size: 50 },
        Packet { stream: Stream::Video, shown: 12000, decoded: 12000, duration: 1500, is_keyframe: false, size: 50 },
    ];
    assert_eq!(export_movie(&packets), expected);
}

#[test]
fn test_chunks_of_one_megabyte_get_the_header_of_ffmpeg() {
    let expected = decode_base64(
        "AAACtG1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAAACGAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAA\
         AAAAAAAAAAAAAAIAAAJAdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAAACGAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAKA\
         AAABaAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAAhgAAAAAAAQAAAAABuG1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAABX5AAAC7gVcQAAAAAAC1oZGxyAAAAAAAAAAB2aWRlAAAA\
         AAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAWNtaW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAEjc3RibAAAAJdzdHNkAAAA\
         AAAAAAEAAACHYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAKAAWgASAAAAEgAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj//wAAAB1hdmNDAWQAH//h\
         AARnZAABrLIBAARo6+yyAAAAFGJ0cnQAAAAAA8ABpAPAAaQAAAAYc3R0cwAAAAAAAAABAAAABAAAC7gAAAAUc3RzcwAAAAAAAAABAAAAAQAAABxzdHNjAAAAAAAAAAEAAAABAAAAAgAA\
         AAEAAAAkc3RzegAAAAAAAAAAAAAABAAJJ8AABtg/AAAAAQAAAAcAAAAYc3RjbwAAAAAAAAACAAEAMAARAC8=",
    );
    let packets = [
        Packet { stream: Stream::Video, shown: 0, decoded: 0, duration: 3000, is_keyframe: true, size: 600_000 },
        Packet { stream: Stream::Video, shown: 3000, decoded: 3000, duration: 3000, is_keyframe: false, size: 448_575 },
        Packet { stream: Stream::Video, shown: 6000, decoded: 6000, duration: 3000, is_keyframe: false, size: 1 },
        Packet { stream: Stream::Video, shown: 9000, decoded: 9000, duration: 3000, is_keyframe: false, size: 7 },
    ];
    assert_eq!(export_movie(&packets), expected);
}

#[test]
fn test_deeply_reordered_pictures_get_the_header_of_ffmpeg() {
    let expected = decode_base64(
        "AAAC2G1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAAADIAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAA\
         AAAAAAAAAAAAAAIAAAJkdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAAADIAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAKA\
         AAABaAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAAyAAAF3AAAQAAAAAB3G1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAABX5AAAFIIVcQAAAAAAC1oZGxyAAAAAAAAAAB2aWRlAAAA\
         AAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAYdtaW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAFHc3RibAAAAJdzdHNkAAAA\
         AAAAAAEAAACHYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAKAAWgASAAAAEgAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj//wAAAB1hdmNDAWQAH//h\
         AARnZAABrLIBAARo6+yyAAAAFGJ0cnQAAAAAAABBoAAAQaAAAAAYc3R0cwAAAAAAAAABAAAABgAAC7gAAAAUc3RzcwAAAAAAAAABAAAAAQAAADhjdHRzAAAAAAAAAAUAAAABAAAXcAAA\
         AAEAAEZQAAAAAQAAC7gAAAABAAAjKAAAAAIAAAAAAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAAGAAAAAQAAABRzdHN6AAAAAAAAAEYAAAAGAAAAFHN0Y28AAAAAAAAAAQABADA=",
    );
    let packets: Vec<Packet> = [0, 5, 1, 4, 2, 3]
        .iter()
        .enumerate()
        .map(|(i, &frame)| picture(frame, i as i64 - 2, 3000, i == 0, 70))
        .collect();
    assert_eq!(export_movie(&packets), expected);
}

#[test]
fn test_deeply_reordered_pictures_that_start_late_last_until_the_end() {
    let packets: Vec<Packet> = [1, 6, 2, 5, 3, 4]
        .iter()
        .enumerate()
        .map(|(i, &frame)| picture(frame, i as i64 - 2, 3000, i == 0, 70))
        .collect();
    let bytes = export_movie(&packets);
    let tracks = Boxes::new(&bytes, None).tracks();
    assert_eq!(tracks[0].table("stts", 2, 8), vec![vec![5, 3000], vec![1, 6000]]);
}

#[test]
fn test_sound_that_arrives_after_the_pictures_gets_the_header_of_ffmpeg() {
    let expected = decode_base64(
        "AAAFam1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAADLIAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAA\
         AAAAAAAAAAAAAAMAAAJwdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAADLIAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAKA\
         AAABaAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAyyAAAAAAAAQAAAAAB6G1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAABX5AAEdpQVcQAAAAAAC1oZGxyAAAAAAAAAAB2aWRlAAAA\
         AAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAZNtaW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAFTc3RibAAAAJdzdHNkAAAA\
         AAAAAAEAAACHYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAKAAWgASAAAAEgAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj//wAAAB1hdmNDAWQAH//h\
         AARnZAABrLIBAARo6+yyAAAAFGJ0cnQAAAAAAAACgAAAAoAAAAAYc3R0cwAAAAAAAAABAAAAGgAAr8gAAAAoc3RzYwAAAAAAAAACAAAAAQAAAAcAAAABAAAAAgAAAAEAAAABAAAAFHN0\
         c3oAAAAAAAAAKAAAABoAAABgc3RjbwAAAAAAAAAUAAEAMAABAawAAQI4AAECxAABA1AAAQPcAAEEaAABBPQAAQWAAAEGDAABBpgAAQckAAEHsAABCDwAAQjIAAEJVAABCeAAAQpsAAEK\
         +AABC4QAAAKGdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAgAAAAAAADKzAAAAAAAAAAAAAAABAQAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAA\
         AAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAyswAACEAAAQAAAAAB/m1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAAArEQACMQAVcQAAAAAAC1oZGxyAAAAAAAAAABzb3VuAAAAAAAAAAAA\
         AAAAU291bmRIYW5kbGVyAAAAAaltaW5mAAAAEHNtaGQAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAAW1zdGJsAAAAe3N0c2QAAAAAAAAAAQAAAGtt\
         cDRhAAAAAAAAAAEAAAAAAAAAAAACABAAAAAArEQAAAAAADNlc2RzAAAAAAOAgIAiAAIABICAgBRAFQAAAAAA+gAAAIaVBYCAgAISEAaAgIABAgAAABRidHJ0AAAAAAAA+gAAAIaVAAAA\
         GHN0dHMAAAAAAAAAAQAAAjEAAAQAAAAAKHN0c2MAAAAAAAAAAgAAAAEAAAABAAAAAQAAABQAAAIeAAAAAQAAABRzdHN6AAAAAAAAAGQAAAIxAAAAYHN0Y28AAAAAAAAAFAABAUgAAQHU\
         AAECYAABAuwAAQN4AAEEBAABBJAAAQUcAAEFqAABBjQAAQbAAAEHTAABB9gAAQhkAAEI8AABCXwAAQoIAAEKlAABCyAAAQusAAAAGnNncGQBAAAAcm9sbAAAAAIAAAAB//8AAAAcc2Jn\
         cAAAAAByb2xsAAAAAQAAAjEAAAAB",
    );
    let mut packets: Vec<Packet> = (0..26).map(|i| picture(i, i, 45000, true, 40)).collect();
    packets.extend((0..561).map(|i| sound(i, 1024, 100)));
    assert_eq!(export_movie(&packets), expected);
}

#[test]
fn test_every_sample_is_found_through_the_tables() {
    let all = reordered_export();
    let bytes = export_movie(&all);
    let tracks = Boxes::new(&bytes, None).tracks();
    assert_eq!(tracks.len(), 2);
    for (track, stream) in tracks.iter().zip([Stream::Video, Stream::Audio]) {
        let packets: Vec<Packet> = all.iter().copied().filter(|p| p.stream == stream).collect();
        let samples = track.samples();
        assert_eq!(
            samples.iter().map(|s| s.1 as i32).collect::<Vec<_>>(),
            packets.iter().map(|p| p.size).collect::<Vec<_>>()
        );
        assert_eq!(
            samples.iter().map(|s| s.2).collect::<Vec<_>>(),
            packets.iter().map(|p| p.decoded - packets[0].decoded).collect::<Vec<_>>()
        );
        assert_eq!(
            samples.iter().map(|s| s.3).collect::<Vec<_>>(),
            packets.iter().map(|p| p.shown - p.decoded).collect::<Vec<_>>()
        );
    }
}

#[test]
fn test_empty_tracks_are_left_out() {
    let packets = [
        Packet { stream: Stream::Video, shown: 0, decoded: 0, duration: 3000, is_keyframe: true, size: 0 },
        Packet { stream: Stream::Audio, shown: 0, decoded: 0, duration: 1024, is_keyframe: true, size: 10 },
    ];
    let bytes = export_movie(&packets);
    let tracks = Boxes::new(&bytes, None).tracks();
    assert_eq!(tracks.iter().map(|t| t.size("vmhd")).collect::<Vec<_>>(), vec![0]);
}

#[test]
fn test_formats_outside_the_container_are_refused() {
    assert!(TrackFormat::h264(65535, 1, 90000, &VIDEO_CONFIG).is_some());
    assert!(TrackFormat::h264(65536, 1, 90000, &VIDEO_CONFIG).is_none());
    assert!(TrackFormat::h264(640, 0, 90000, &VIDEO_CONFIG).is_none());
    assert!(TrackFormat::h264(640, 360, 0, &VIDEO_CONFIG).is_none());
    assert!(TrackFormat::h264(640, 360, 90000, &[0, 0, 0, 1, 0x67]).is_none());
    assert!(TrackFormat::h264(640, 360, 90000, &[]).is_none());
    assert!(TrackFormat::aac(0, 2, 64000, &AUDIO_CONFIG).is_none());
    assert!(TrackFormat::aac(44100, 3, 64000, &AUDIO_CONFIG).is_none());
    assert!(TrackFormat::aac(44100, 2, 64000, &[]).is_none());
}

#[test]
fn test_the_largest_packets_get_their_own_chunks() {
    let mut track = Track::new(TrackFormat::h264(1, 1, 90000, &VIDEO_CONFIG).unwrap());
    for index in 0..3i64 {
        track.add(
            Sample {
                decode_time: index,
                display_delay: 0,
                size: i32::MAX,
                position: index * i64::from(i32::MAX),
                is_keyframe: true,
            },
            1,
        );
    }
    assert_eq!(track.chunks().iter().map(|c| c.sample_count).collect::<Vec<_>>(), vec![1, 1, 1]);
}

#[test]
fn test_large_files_and_long_videos_use_wide_fields() {
    let limit = i64::from(u32::MAX) - 8;
    let mut expected_small = vec![0, 0, 0, 8];
    expected_small.extend_from_slice(b"free");
    expected_small.extend_from_slice(&[255, 255, 255, 255]);
    expected_small.extend_from_slice(b"mdat");
    assert_eq!(media_prefix(limit), expected_small);

    let mut expected_large = vec![0, 0, 0, 1];
    expected_large.extend_from_slice(b"mdat");
    expected_large.extend_from_slice(&[0, 0, 0, 1, 0, 0, 0, 8]);
    assert_eq!(media_prefix(limit + 1), expected_large);

    let make = |position: i64, duration: i64| {
        let mut track = Track::new(TrackFormat::h264(1, 1, 90000, &VIDEO_CONFIG).unwrap());
        track.add(Sample { decode_time: 0, display_delay: 0, size: 5, position, is_keyframe: true }, duration);
        movie(&[track])
    };
    let b1 = make(i64::from(u32::MAX), 1);
    assert_eq!(Boxes::new(&b1, None).tracks()[0].body("stco"), vec![0, 0, 0, 0, 0, 0, 0, 1, 255, 255, 255, 255]);
    let b2 = make(i64::from(u32::MAX) + 1, 1);
    assert_eq!(Boxes::new(&b2, None).tracks()[0].body("co64"), vec![0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0]);
    let b3 = make(0, i64::from(i32::MAX));
    assert_eq!(Boxes::new(&b3, None).tracks()[0].size("mdhd"), 32);
    let b4 = make(0, i64::from(i32::MAX) + 1);
    assert_eq!(Boxes::new(&b4, None).tracks()[0].size("mdhd"), 44);
    assert_eq!(file_type().len(), 32);
    assert_eq!(free_space(16), [0, 0, 0, 16, b'f', b'r', b'e', b'e']);
}
