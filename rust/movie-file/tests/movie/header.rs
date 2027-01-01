use crate::boxes::Boxes;
use crate::file::{AUDIO_CONFIG, Packet, Stream, VIDEO_CONFIG, export, picture, reordered_export, sound};
use movie_file::{Sample, Track, TrackFormat, file_type, free_space, media_prefix, movie};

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

fn assert_header(packets: &[Packet], expected: &[u8]) {
    let bytes = export(packets);
    assert_eq!(&bytes[32..32 + expected.len()], expected);
    assert_eq!(Boxes::new(&bytes).names(), ["ftyp", "moov", "free", "free", "mdat"]);
}

#[test]
fn test_reordered_pictures_and_primed_sound_get_the_header_of_ffmpeg() {
    let expected = decode_base64(
        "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",
    );
    assert_header(&reordered_export(), &expected);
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
    assert_header(&packets, &expected);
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
    assert_header(&packets, &expected);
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
    assert_header(&packets, &expected);
}

#[test]
fn test_deeply_reordered_pictures_that_start_late_last_until_the_end() {
    let packets: Vec<Packet> = [1, 6, 2, 5, 3, 4]
        .iter()
        .enumerate()
        .map(|(i, &frame)| picture(frame, i as i64 - 2, 3000, i == 0, 70))
        .collect();
    let bytes = export(&packets);
    let tracks = Boxes::new(&bytes).tracks();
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
    assert_header(&packets, &expected);
}

#[test]
fn test_empty_tracks_are_left_out() {
    let packets = [
        Packet { stream: Stream::Video, shown: 0, decoded: 0, duration: 3000, is_keyframe: true, size: 0 },
        Packet { stream: Stream::Audio, shown: 0, decoded: 0, duration: 1024, is_keyframe: true, size: 10 },
    ];
    let bytes = export(&packets);
    let tracks = Boxes::new(&bytes).tracks();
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
    assert_eq!(Boxes::new(&b1).tracks()[0].body("stco"), vec![0, 0, 0, 0, 0, 0, 0, 1, 255, 255, 255, 255]);
    let b2 = make(i64::from(u32::MAX) + 1, 1);
    assert_eq!(Boxes::new(&b2).tracks()[0].body("co64"), vec![0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0]);
    let b3 = make(0, i64::from(i32::MAX));
    assert_eq!(Boxes::new(&b3).tracks()[0].size("mdhd"), 32);
    let b4 = make(0, i64::from(i32::MAX) + 1);
    assert_eq!(Boxes::new(&b4).tracks()[0].size("mdhd"), 44);
    assert_eq!(file_type().len(), 32);
    assert_eq!(free_space(16), [0, 0, 0, 16, b'f', b'r', b'e', b'e']);
}
