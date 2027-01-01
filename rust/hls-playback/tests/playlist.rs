use telegram_hls_playback::{Playlist, PlaylistError, Segment};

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
#EXTINF:5
#EXT-X-BYTERANGE:436651@874711
mtproto:1234567890123456789
#EXTINF:5
#EXT-X-BYTERANGE:424971@1311362
mtproto:1234567890123456789
#EXTINF:5
#EXT-X-BYTERANGE:352081@1736333
mtproto:1234567890123456789
#EXTINF:1.75
#EXT-X-BYTERANGE:75211@2088414
mtproto:1234567890123456789

#EXT-X-ENDLIST

";
const MAP: &str = "#EXT-X-MAP:URI=\"mtproto:42\",BYTERANGE=\"1000@0\"";

fn parse(text: &str) -> Result<Playlist, PlaylistError> {
    Playlist::parse(text.as_bytes())
}

fn playlist(lines: &[&str]) -> String {
    ["#EXTM3U"].iter().chain(lines).copied().collect::<Vec<_>>().join("\n")
}

fn only_segment() -> Vec<Segment> {
    vec![Segment { start: 0.0, duration: 5.0, bytes: 20..30 }]
}

fn close(value: f64, expected: f64) {
    assert!((value - expected).abs() < 1e-12, "{value} {expected}");
}

#[test]
fn a_playlist_of_the_server_is_read() {
    let playlist = parse(REAL).unwrap();
    assert_eq!((playlist.target_duration, playlist.media_sequence), (5, 1));
    assert_eq!((playlist.init.clone(), playlist.segments.len()), (0..1420, 6));
    assert_eq!(playlist.segments[0], Segment { start: 0.0, duration: 5.0, bytes: 1552..437_905 });
    assert_eq!(playlist.segments[5], Segment { start: 25.0, duration: 1.75, bytes: 2_088_414..2_163_625 });
    assert_eq!((playlist.duration, playlist.mean_duration()), (26.75, 26.75 / 6.0));
    assert_eq!(playlist.resource, "mtproto:1234567890123456789");
    assert_eq!(parse(&REAL.replace('\n', "\r\n")), Ok(playlist.clone()));
    assert_eq!(parse(&format!("\u{feff}\n{REAL}")), Ok(playlist.clone()));
    assert_eq!(parse(&format!("\u{feff}\u{a0}\r\n \t\n\u{2028}\n{REAL}")), Ok(playlist));
}

#[test]
fn every_number_of_a_long_playlist_is_read() {
    const COUNT: usize = 1440;
    let duration = |index| if index % 2 == 0 { 5.0 } else { 4.83333 };
    let mut text = format!("#EXTM3U\n#EXT-X-TARGETDURATION:5\n{MAP}\n");
    for index in 0..COUNT {
        let (length, offset) = (1000 + index, 20_000 + index * 3000);
        text += &format!("#EXTINF:{}\n#EXT-X-BYTERANGE:{length}@{offset}\nmtproto:42\n", duration(index));
    }
    let playlist = parse(&text).unwrap();
    let mut start = 0.0;
    for (index, segment) in playlist.segments.iter().enumerate() {
        let offset = 20_000 + index as i64 * 3000;
        let bytes = offset..offset + 1000 + index as i64;
        assert_eq!(*segment, Segment { start, duration: duration(index), bytes });
        start += duration(index);
    }
    assert_eq!((playlist.segments.len(), playlist.duration), (COUNT, start));
}

#[test]
fn only_line_feeds_end_a_line() {
    let lines = ["#EXTM3U", "#EXTINF:5", "#EXT-X-BYTERANGE:10@20", "mtproto:1"];
    let text = lines.join("\r\r\n");
    assert_eq!(parse(&format!("{text}\r")).unwrap().segments, only_segment());
    assert_eq!(parse(&format!("{text}\r\r")).unwrap().resource, "mtproto:1\r");
    assert_eq!(parse(&lines.join("\r\r\r\n")), Err(PlaylistError::NotPlaylist));
    for mark in ["\r\r\r\n", "\r", "\u{85}", "\u{2028}"] {
        let text = playlist(&[&format!("#EXTINF:5{mark}#EXT-X-BYTERANGE:10@20"), "mtproto:1"]);
        assert_eq!(parse(&text), Err(PlaylistError::Malformed("EXTINF")), "{mark:?}");
    }
}

#[test]
fn spaces_around_lines_and_numbers_do_not_count() {
    for lines in [
        [
            "\u{a0}#EXTINF:\u{2003} 5\u{200b}\u{3000},name\t",
            " \u{a0}",
            "\t#EXT-X-BYTERANGE: 10@20\u{a0} ",
            " \u{a0}mtproto:1 \u{3000}",
        ],
        ["\t #EXTINF:\t5 ,name", " \t", " \t#EXT-X-BYTERANGE:\t10@20 ", "\tmtproto:1 \t"],
    ] {
        let playlist = parse(&playlist(&lines)).unwrap();
        assert_eq!((playlist.segments, playlist.resource.as_str()), (only_segment(), "mtproto:1"));
    }
    assert_eq!(parse(&format!(" {REAL}")), Err(PlaylistError::NotPlaylist));
    let split = playlist(&["#EXTINF:5", "#EXT-X-BYTERANGE:10 @20", "mtproto:1"]);
    assert_eq!(parse(&split), Err(PlaylistError::Malformed("EXT-X-BYTERANGE")));
}

#[test]
fn titles_and_other_alphabets_are_accepted() {
    let text = playlist(&[
        "#EXTINF:5,\u{431}, name",
        "#EXT-X-BYTERANGE:10@20",
        "\u{44f}:1",
        "#EXTINF:4.5,",
        "#EXT-X-BYTERANGE:5",
        "\u{44f}:1",
    ]);
    let playlist = parse(&text).unwrap();
    assert_eq!(playlist.segments[0], only_segment()[0]);
    assert_eq!(playlist.segments[1], Segment { start: 5.0, duration: 4.5, bytes: 30..35 });
    assert_eq!(playlist.resource, "\u{44f}:1");
}

#[test]
fn starts_add_up_without_rounding() {
    let lines = [
        "#EXTINF:5.005",
        "#EXT-X-BYTERANGE:200000@1100",
        "mtproto:42",
        "#EXTINF:4.83333",
        "#EXT-X-BYTERANGE:180000",
        "mtproto:42",
        "#EXTINF:0.333333",
        "#EXT-X-BYTERANGE:15000",
        "mtproto:42",
    ];
    let playlist = parse(&playlist(&lines)).unwrap();
    close(playlist.segments[1].start, 5.005);
    close(playlist.segments[2].start, 5.005 + 4.83333);
    close(playlist.segments[2].end(), playlist.duration);
    assert_eq!(playlist.opening(10.0), Some(0..396_100));
}

#[test]
fn a_range_without_an_offset_follows_the_one_before_it() {
    let lines = [
        "#EXT-X-MAP:URI=\"mtproto:42\",BYTERANGE=\"1000\"",
        "#EXTINF:5",
        "#EXT-X-BYTERANGE:200000@1100",
        "mtproto:42",
        "#EXTINF:5",
        "#EXT-X-BYTERANGE:180000",
        "mtproto:42",
        "#EXTINF:5",
        "#EXT-X-BYTERANGE:150000",
        "mtproto:42",
    ];
    let playlist = parse(&playlist(&lines)).unwrap();
    assert_eq!(playlist.init, 0..1000);
    let ranges: Vec<_> = playlist.segments.into_iter().map(|segment| segment.bytes).collect();
    assert_eq!(ranges, [1100..201_100, 201_100..381_100, 381_100..531_100]);
}

#[test]
fn what_a_stored_playlist_does_not_need() {
    let without = |text: &str| parse(&REAL.replace(text, "")).unwrap();
    assert_eq!(without("#EXT-X-ENDLIST\n").segments.len(), 6);
    assert_eq!(without("#EXT-X-TARGETDURATION:5\n").target_duration, 5);
    assert_eq!(without(",BYTERANGE=\"1420@0\"").init, 0..1552);
    let map = "#EXT-X-MAP:URI=\"mtproto:1234567890123456789\",BYTERANGE=\"1420@0\"\n";
    assert_eq!(without(map).init, 0..1552);
}

#[test]
fn a_broken_playlist_is_refused() {
    let segment = "#EXTINF:5\n#EXT-X-BYTERANGE:200000@1100\nmtproto:42";
    for (lines, expected) in [
        (
            vec!["#EXT-X-TARGETDURATION:5", "#EXT-X-TARGETDURATION:6", segment],
            PlaylistError::Duplicate("EXT-X-TARGETDURATION"),
        ),
        (vec!["#EXT-X-VERSION:6", "#EXT-X-VERSION:6", segment], PlaylistError::Duplicate("EXT-X-VERSION")),
        (vec!["#EXT-X-ENDLIST", "#EXT-X-ENDLIST", segment], PlaylistError::Duplicate("EXT-X-ENDLIST")),
        (vec!["#EXT-X-TARGETDURATION:5.5", segment], PlaylistError::Malformed("EXT-X-TARGETDURATION")),
        (vec![segment, "#EXT-X-MEDIA-SEQUENCE:1"], PlaylistError::SequenceAfterSegment),
        (vec![MAP, segment, "#EXTINF:5", "#EXT-X-BYTERANGE:1", "mtproto:43"], PlaylistError::SeveralResources),
        (vec!["#EXT-X-MAP:BYTERANGE=\"1@0\"", segment], PlaylistError::Malformed("EXT-X-MAP")),
        (vec![MAP, "#EXTINF:5", "mtproto:42"], PlaylistError::Malformed("EXT-X-BYTERANGE")),
        (vec![MAP, "#EXTINF:-5", "#EXT-X-BYTERANGE:1", "mtproto:42"], PlaylistError::Malformed("EXTINF")),
        (vec!["#EXTINF:5", "#EXT-X-BYTERANGE:10", "mtproto:42"], PlaylistError::MissingInit),
        (vec![MAP, "#EXTINF:5", "#EXT-X-BYTERANGE:10"], PlaylistError::NoSegments),
        (
            vec![MAP, "#EXTINF:5", "#EXT-X-BYTERANGE:10@9223372036854775800", "mtproto:42"],
            PlaylistError::Malformed("EXT-X-BYTERANGE"),
        ),
        (
            vec!["#EXT-X-MAP:URI=\"mtproto:42\",BYTERANGE=\"10@9223372036854775800\"", segment],
            PlaylistError::Malformed("EXT-X-MAP"),
        ),
        (vec![MAP, "#EXTINF:1e30", "#EXT-X-BYTERANGE:1", "mtproto:42"], PlaylistError::Malformed("EXTINF")),
    ] {
        assert_eq!(parse(&playlist(&lines)), Err(expected), "{lines:?}");
    }
    assert_eq!(parse(&REAL[8..]), Err(PlaylistError::NotPlaylist));
    assert_eq!(parse(&REAL.replacen("#EXTM3U", "#EXTM3U trailing", 1)), Err(PlaylistError::NotPlaylist));
    assert_eq!(parse(""), Err(PlaylistError::NotPlaylist));
    assert_eq!(Playlist::parse(&[0xff, 0xfe]), Err(PlaylistError::NotUtf8));
}

#[test]
fn a_segment_begins_at_its_border() {
    let playlist = parse(REAL).unwrap();
    for (time, index) in [(5.0, Some(1)), (4.999, Some(0)), (26.749, Some(5)), (26.75, None), (-1.0, Some(0))] {
        assert_eq!(playlist.index_at(time), index, "{time}");
    }
}

#[test]
fn the_opening_holds_the_header_and_the_first_seconds() {
    assert_eq!(parse(REAL).unwrap().opening(10.0), Some(0..874_711));
    let lines = [
        "#EXT-X-MAP:URI=\"video.mp4\",BYTERANGE=\"10@100\"",
        "#EXTINF:2,",
        "#EXT-X-BYTERANGE:20@20",
        "video.mp4",
        "#EXTINF:2,",
        "#EXT-X-BYTERANGE:20@110",
        "video.mp4",
    ];
    let playlist = parse(&playlist(&lines)).unwrap();
    assert_eq!((playlist.opening(1.0), playlist.opening(3.0)), (Some(0..110), Some(0..130)));
}
