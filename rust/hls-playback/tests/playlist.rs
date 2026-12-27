use telegram_hls_playback::{Playlist, PlaylistError, Segment, Tag, read_playlist};

const REAL: &str = "#EXTM3U
#EXT-X-TARGETDURATION:5
#EXT-X-VERSION:6
#EXT-X-MEDIA-SEQUENCE:1
#EXT-X-INDEPENDENT-SEGMENTS
#EXT-X-MAP:URI=\"mtproto:1234567890123456789\",BYTERANGE=\"1420@0\"
#EXTINF:5
#EXT-X-BYTERANGE:436353@1552
mtproto:1234567890123456789
#EXTINF:5
#EXT-X-BYTERANGE:436806@437905
mtproto:1234567890123456789
#EXTINF:1.75
#EXT-X-BYTERANGE:75211@2088414
mtproto:1234567890123456789

#EXT-X-ENDLIST

";
const FEW: [&str; 4] = ["#EXTM3U", "#EXTINF:5", "#EXT-X-BYTERANGE:10@20", "mtproto:1"];

fn read(text: &str) -> Result<(Playlist<'_>, Vec<Segment>), PlaylistError> {
    let mut segments = vec![];
    read_playlist(text, |segment| segments.push(segment)).map(|playlist| (playlist, segments))
}

fn few(changes: &[(usize, &str)], end: &str) -> String {
    let mut lines = FEW;
    changes.iter().for_each(|&(index, line)| lines[index] = line);
    lines.join(end)
}

#[track_caller]
fn refuses(text: &str, error: PlaylistError) {
    assert_eq!(read(text).err(), Some(error), "{text:?}");
}

fn only() -> Vec<Segment> {
    vec![Segment { start: 0.0, duration: 5.0, bytes: 20..30 }]
}

#[test]
fn the_playlists_of_the_server_are_read() {
    let segments = vec![
        Segment { start: 0.0, duration: 5.0, bytes: 1552..437_905 },
        Segment { start: 5.0, duration: 5.0, bytes: 437_905..874_711 },
        Segment { start: 10.0, duration: 1.75, bytes: 2_088_414..2_163_625 },
    ];
    let playlist = Playlist {
        target_duration: 5,
        media_sequence: 1,
        init: 0..1420,
        resource: "mtproto:1234567890123456789",
        total_duration: 11.75,
    };
    for text in [REAL.to_owned(), REAL.replace('\n', "\r\n"), format!("\u{feff}\n{REAL}")] {
        assert_eq!(read(&text), Ok((playlist.clone(), segments.clone())));
    }
}

#[test]
fn every_number_of_a_long_playlist_is_read() {
    let count = 1440;
    for end in ["\n", "\r\n"] {
        let mut text = ["#EXTM3U", "#EXT-X-MAP:URI=\"mtproto:1\",BYTERANGE=\"1420@0\"", ""].join(end);
        for index in 0..count {
            let duration = if index % 2 == 0 { "5" } else { "4.83333" };
            let (length, start) = (1000 + index, 20_000 + index * 3000);
            text += &[&format!("#EXTINF:{duration}"), &format!("#EXT-X-BYTERANGE:{length}@{start}"), "mtproto:1", ""]
                .join(end);
        }
        let (playlist, segments) = read(&text).expect("a playlist");
        let mut start = 0.0;
        for (index, segment) in (0..).zip(&segments) {
            let duration = if index % 2 == 0 { 5.0 } else { 4.83333 };
            let first = 20_000 + index * 3000;
            assert_eq!(*segment, Segment { start, duration, bytes: first..first + 1000 + index });
            start += duration;
        }
        assert_eq!((segments.len(), playlist.total_duration), (count as usize, start));
    }
}

#[test]
fn lines_end_only_at_line_feeds() {
    let text = few(&[], "\r\r\n");
    assert_eq!(read(&format!("{text}\r")).expect("a playlist").1, only());
    assert_eq!(read(&format!("{text}\r\r")).expect("a playlist").0.resource, "mtproto:1\r");
    refuses(&few(&[], "\r\r\r\n"), PlaylistError::NotM3u8);
    refuses(&few(&[(1, "#EXTINF:5\r\r\r")], "\n"), PlaylistError::MalformedTag(Tag::Extinf));
    for other in ["\r", "\u{85}", "\u{2028}"] {
        let line = format!("#EXTINF:5{other}#EXT-X-BYTERANGE:10@20");
        refuses(&few(&[(1, &line)], "\n"), PlaylistError::MalformedTag(Tag::Extinf));
    }
}

#[test]
fn spaces_of_every_kind_are_trimmed() {
    for changes in [
        [
            (1, "\u{a0}#EXTINF:\u{2003} 5\u{3000},name\t\n \u{a0}"),
            (2, "\t#EXT-X-BYTERANGE: 10@20\u{a0} "),
            (3, " \u{a0}mtproto:1 \u{3000}"),
        ],
        [(1, "\t #EXTINF:\t5 ,name\n \t"), (2, " \t#EXT-X-BYTERANGE:\t10@20 "), (3, "\tmtproto:1 \t")],
        [(1, "\u{200b}#EXTINF:\u{205f}5\u{200b}"), (2, "\u{1680}#EXT-X-BYTERANGE:10@20"), (3, "mtproto:1\u{202f}")],
    ] {
        let text = few(&changes, "\n");
        let (playlist, segments) = read(&text).expect("a playlist");
        assert_eq!((playlist.resource, segments), ("mtproto:1", only()));
    }
    assert!(read(&format!("\u{feff}\u{a0}\r\n \t\n\u{2028}\n \u{301}\n{REAL}")).is_ok());
    refuses(&format!("\u{200b}\n{REAL}"), PlaylistError::NotM3u8);
    refuses(&format!(" {REAL}"), PlaylistError::NotM3u8);
    refuses(&few(&[(2, "#EXT-X-BYTERANGE:10 @20")], "\n"), PlaylistError::MalformedTag(Tag::ByteRange));
    refuses(&few(&[(2, "#EXT-X-BYTERANGE:10@\u{180e}20")], "\n"), PlaylistError::MalformedTag(Tag::ByteRange));
}

#[test]
fn marks_inside_a_longer_character_are_not_marks() {
    for (index, line, tag) in [
        (1, "#\u{20e3}EXTINF:5", Tag::ByteRange),
        (1, "#EXTINF:5,\u{301}", Tag::Extinf),
        (2, "#EXT-X-BYTERANGE:10@\u{301}20", Tag::ByteRange),
        (2, "#EXT-X-BYTERANGE:10\u{600}@20", Tag::ByteRange),
    ] {
        refuses(&few(&[(index, line)], "\n"), PlaylistError::MalformedTag(tag));
    }
    let text = few(&[(1, "#EXTINF:\u{301}x\n#EXTINF:5,\u{431}"), (3, "\u{44f}:1")], "\n");
    let (playlist, segments) = read(&text).expect("a playlist");
    assert_eq!((playlist.resource, segments), ("\u{44f}:1", only()));
}

#[test]
fn resources_are_compared_as_text() {
    let two = |second: &str| format!("{}\n{}", few(&[(3, "caf\u{e9}")], "\n"), [FEW[1], FEW[2], second].join("\n"));
    let text = two("cafe\u{301}");
    let (playlist, segments) = read(&text).expect("a playlist");
    assert_eq!((playlist.resource, segments.len()), ("caf\u{e9}", 2));
    refuses(&two("cafe"), PlaylistError::MultipleResources);
}

#[test]
fn a_missing_offset_goes_on_from_the_last_segment() {
    let text = "#EXTM3U\n#EXT-X-MAP:URI=\"a\",BYTERANGE=\"1000\"\n#EXTINF:5\n#EXT-X-BYTERANGE:200000@1100\na\n#EXTINF:5\n#EXT-X-BYTERANGE:180000\na\n#EXT-X-BYTERANGE:150000\na";
    let (playlist, segments) = read(text).expect("a playlist");
    assert_eq!(playlist.init, 0..1000);
    assert_eq!(segments[1].bytes, 201_100..381_100);
    assert_eq!(segments[2], Segment { start: 10.0, duration: 0.0, bytes: 381_100..531_100 });
}

#[test]
fn missing_tags_are_made_up_for() {
    let longest = REAL.replace("#EXT-X-TARGETDURATION:5\n", "").replace("INF:1.75", "INF:6.01");
    assert_eq!(read(&longest).expect("a playlist").0.target_duration, 7);
    let no_range = REAL.replace(",BYTERANGE=\"1420@0\"", "");
    assert_eq!(read(&no_range).expect("a playlist").0.init, 0..1552);
    let no_map = REAL.replace("#EXT-X-MAP:URI=\"mtproto:1234567890123456789\",BYTERANGE=\"1420@0\"\n", "");
    assert_eq!(read(&no_map).expect("a playlist").0.init, 0..1552);
    refuses(&few(&[(2, "#EXT-X-BYTERANGE:10@0")], "\n"), PlaylistError::MissingInitSegment);
}

#[test]
fn refusals_name_the_tag() {
    for (tag, value) in [
        ("#EXT-X-VERSION:1", PlaylistError::DuplicateTag(Tag::Version)),
        ("#EXT-X-TARGETDURATION:1", PlaylistError::DuplicateTag(Tag::TargetDuration)),
        ("#EXT-X-MEDIA-SEQUENCE:1", PlaylistError::DuplicateTag(Tag::MediaSequence)),
        ("#EXT-X-PLAYLIST-TYPE:VOD", PlaylistError::DuplicateTag(Tag::PlaylistType)),
        ("#EXT-X-ENDLIST", PlaylistError::DuplicateTag(Tag::EndList)),
    ] {
        refuses(&few(&[(0, &format!("#EXTM3U\n{tag}\n{tag}"))], "\n"), value);
    }
    refuses(&few(&[(3, "mtproto:1\n#EXT-X-MEDIA-SEQUENCE:1")], "\n"), PlaylistError::MediaSequenceAfterSegment);
    refuses(&few(&[(3, "mtproto:1\n#EXT-X-BYTERANGE:1\nmtproto:2")], "\n"), PlaylistError::MultipleResources);
    refuses(&few(&[(0, "#EXTM3U trailing")], "\n"), PlaylistError::NotM3u8);
    refuses("", PlaylistError::NotM3u8);
    refuses("#EXTM3U", PlaylistError::NoSegments);
    refuses(&few(&[(0, "#EXTM3U\n#EXT-X-MAP:URI=\"\"")], "\n"), PlaylistError::MalformedTag(Tag::Map));
    refuses(&few(&[(0, "#EXTM3U\n#EXT-X-VERSION:+1")], "\n"), PlaylistError::MalformedTag(Tag::Version));
}

#[test]
fn numbers_that_overflow_are_refused() {
    let map = "#EXTM3U\n#EXT-X-MAP:URI=\"mtproto:1\",BYTERANGE=\"10@9223372036854775800\"";
    refuses(&few(&[(0, map)], "\n"), PlaylistError::MalformedTag(Tag::Map));
    let range = "#EXT-X-BYTERANGE:10@9223372036854775800";
    refuses(&few(&[(2, range)], "\n"), PlaylistError::MalformedTag(Tag::ByteRange));
    refuses(&few(&[(1, "#EXTINF:1e30")], "\n"), PlaylistError::MalformedTag(Tag::Extinf));
    refuses(&few(&[(1, "#EXTINF:9223372036854775808")], "\n"), PlaylistError::MalformedTag(Tag::Extinf));
    assert!(read(&few(&[(1, "#EXTINF:9223372036854774784")], "\n")).is_ok());
    let largest =
        format!("#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:{0}\n{1}\na\n#EXTINF:{0}\n{1}\na", f64::MAX, FEW[2]);
    refuses(&largest, PlaylistError::MalformedTag(Tag::Extinf));
}

#[test]
fn durations_are_read_as_swift_reads_a_double() {
    let read =
        |text: &str| read(&few(&[(1, &format!("#EXTINF:{text}"))], "\n")).map(|(_, segments)| segments[0].duration);
    for (text, value) in [
        ("5.", 5.0),
        (".5", 0.5),
        ("+5", 5.0),
        ("-0", 0.0),
        ("1E-3", 0.001),
        ("1e-400", 0.0),
        ("0x10", 16.0),
        ("0x1.8P3", 12.0),
        ("0x1p-1074", 5e-324),
        ("0x1p-1075", 0.0),
        ("0x1.8p-1075", 5e-324),
        ("0x1.00000000000008p0", 1.0),
        ("0x1.000000000000080000000000000001p0", 1.000_000_000_000_000_2),
    ] {
        assert_eq!(read(text), Ok(value), "{text}");
    }
    for text in ["", ".", "-1", "1e", "1e400", "inf", "nan", "0X10", "0x", "0x1p", "0x1p1024", "1_0", "5\u{301}", "5\0"]
    {
        assert_eq!(read(text), Err(PlaylistError::MalformedTag(Tag::Extinf)), "{text}");
    }
}
