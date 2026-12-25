use media_playback::inspect;

const TONE: &[u8] = include_bytes!("media/tone.mp3");
const MOVIE: &[u8] = include_bytes!("media/tone.mp4");
const BLOCK: usize = 256 << 10;

type Song = (f64, String, String);

fn request(question: u8, size: u64, parts: &[(usize, &[u8])]) -> Vec<u8> {
    let mut out = [&[question][..], &[0, 0, 1, 64, 0, 0, 1, 64], &size.to_be_bytes(), &(parts.len() as u32).to_be_bytes()].concat();
    for (offset, bytes) in parts {
        out.extend([&(*offset as u64).to_be_bytes()[..], &(bytes.len() as u32).to_be_bytes(), bytes].concat());
    }
    out
}

fn ask(question: u8, file: &[u8]) -> (Option<Vec<u8>>, Vec<usize>) {
    let mut asked = vec![0];
    loop {
        let parts: Vec<_> = asked.iter().map(|&at| (at, &file[at..file.len().min(at + BLOCK)])).collect();
        match inspect(&request(question, file.len() as u64, &parts)) {
            Some(reply) if reply[0] == 0 => {
                let offset = u64::from_be_bytes(reply[1..].try_into().unwrap()) as usize;
                assert!(offset < file.len() && offset.is_multiple_of(BLOCK) && !asked.contains(&offset), "{offset} after {asked:?}");
                asked.push(offset);
            }
            reply => return (reply.map(|reply| reply[1..].to_vec()), asked),
        }
    }
}

fn field<'a>(rest: &mut &'a [u8]) -> &'a [u8] {
    let (length, tail) = rest.split_first_chunk().unwrap();
    let (bytes, tail) = tail.split_at(u32::from_be_bytes(*length) as usize);
    *rest = tail;
    bytes
}

fn song(file: &[u8]) -> Option<Song> {
    let reply = ask(1, file).0?;
    let (length, mut rest) = reply.split_first_chunk().unwrap();
    let mut text = || String::from_utf8(field(&mut rest).to_vec()).unwrap();
    let song = (f64::from_be_bytes(*length), text(), text());
    assert!(rest.is_empty());
    Some(song)
}

fn names(file: &[u8]) -> (String, String) {
    let song = song(file).unwrap();
    (song.1, song.2)
}

fn cover(file: &[u8]) -> Option<Vec<u8>> {
    let reply = ask(2, file).0?;
    let mut rest = &reply[..];
    let cover = field(&mut rest).to_vec();
    assert!(rest.is_empty());
    Some(cover)
}

fn pair(title: &str, performer: &str) -> (String, String) {
    (title.into(), performer.into())
}

fn safe(size: usize) -> [u8; 4] {
    [21, 14, 7, 0].map(|shift| (size >> shift) as u8 & 0x7f)
}

fn frame(name: &str, body: &[u8]) -> Vec<u8> {
    [name.as_bytes(), &safe(body.len()), &[0, 0], body].concat()
}

fn text(name: &str, text: &str) -> Vec<u8> {
    frame(name, &[&[3], text.as_bytes()].concat())
}

fn picture(kind: u8, bytes: &[u8]) -> Vec<u8> {
    frame("APIC", &[&b"\0image/jpeg\0"[..], &[kind, 0], bytes].concat())
}

fn tagged(version: u8, frames: &[Vec<u8>], audio: &[u8]) -> Vec<u8> {
    let frames = frames.concat();
    [&b"ID3"[..], &[version, 0, 0], &safe(frames.len()), &frames, audio].concat()
}

fn old_tag(title: &str, performer: &str) -> Vec<u8> {
    let mut tag = b"TAG".to_vec();
    for (text, length) in [(title, 30), (performer, 30), ("", 65)] {
        tag.extend(text.bytes().chain(std::iter::repeat(0)).take(length));
    }
    tag
}

fn bx(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    [&(8 + body.len() as u32).to_be_bytes()[..], name, body].concat()
}

fn movie(items: &[(&[u8; 4], u8, &[u8])]) -> Vec<u8> {
    let at = |name: &[u8]| MOVIE.windows(4).rposition(|part| part == name).unwrap() - 4;
    let (moov, udta) = (at(b"moov"), at(b"udta"));
    let handler = &MOVIE[at(b"hdlr")..at(b"ilst")];
    let items: Vec<u8> = items.iter().flat_map(|(name, kind, value)| bx(name, &bx(b"data", &[&[0, 0, 0, *kind, 0, 0, 0, 0], *value].concat()))).collect();
    let tags = bx(b"udta", &bx(b"meta", &[&[0; 4], handler, &bx(b"ilst", &items)].concat()));
    [&MOVIE[..moov], &bx(b"moov", &[&MOVIE[moov + 8..udta], &tags].concat())].concat()
}

fn flac(comments: &[&str], cover: &[u8]) -> Vec<u8> {
    let block = |kind: u8, body: &[u8]| [&[kind], &(body.len() as u32).to_be_bytes()[1..], body].concat();
    let format = (44_100u64 << 44 | 15 << 36 | 88_200).to_be_bytes();
    let info = [&[18, 0, 18, 0, 0, 0, 0, 0, 0, 0][..], &format, &[0; 16]].concat();
    let mut words = [&0u32.to_le_bytes()[..], &(comments.len() as u32).to_le_bytes()].concat();
    for comment in comments {
        words.extend([&(comment.len() as u32).to_le_bytes()[..], comment.as_bytes()].concat());
    }
    let picture = [&3u32.to_be_bytes()[..], &10u32.to_be_bytes(), b"image/jpeg", &[0; 20], &(cover.len() as u32).to_be_bytes(), cover].concat();
    let silence = b"\xff\xf8\x59\x08\x00\x3c\x00\x00\x00\x0c\x8e\xff\xf8\x59\x08\x01\x3b\x00\x00\x00\x60\xf6";
    [&b"fLaC"[..], &block(0, &info), &block(4, &words), &block(0x86, &picture), silence].concat()
}

fn wav(channels: u16, bits: u16, rate: u32) -> Vec<u8> {
    let format = [&[1, 0][..], &channels.to_le_bytes(), &rate.to_le_bytes(), &rate.to_le_bytes(), &[1, 0], &bits.to_le_bytes()].concat();
    [&b"RIFF\xff\xff\xff\xffWAVEfmt \x10\0\0\0"[..], &format, b"data\0\0\0\xf0", &[128; 4096]].concat()
}

#[test]
fn reads_the_title_the_performer_and_the_length() {
    let file = tagged(4, &[text("TPE1", "Alex Ray"), text("TALB", "Album"), text("TIT2", "Утро")], TONE);
    let (length, title, performer) = song(&file).unwrap();
    assert!((length - 1.).abs() < 0.03, "{length}");
    assert_eq!((title, performer), pair("Утро", "Alex Ray"));
    assert_eq!(names(TONE), pair("", ""));
    assert_eq!(names(include_bytes!("media/voice.ogg")), pair("", ""));
    let short = |name: &str, text: &str| [name.as_bytes(), &[0, 0, text.len() as u8 + 1, 0], text.as_bytes()].concat();
    assert_eq!(names(&tagged(2, &[short("TT2", "Old"), short("TP1", "Names")], TONE)), pair("Old", "Names"));
}

#[test]
fn takes_the_first_value_and_the_old_tag_last() {
    let old = [TONE, &old_tag("Old title", "Old performer")].concat();
    assert_eq!(names(&old), pair("Old title", "Old performer"));
    assert_eq!(names(&tagged(4, &[text("TIT2", "New title")], &old)), pair("New title", "Old performer"));
    let many = [text("TIT2", ""), text("TIT2", "One"), text("TIT2", "Two"), text("TPE1", "First\0Second")];
    assert_eq!(names(&tagged(4, &many, TONE)), pair("One", "First"));
}

#[test]
fn only_an_mp4_names_somebody_else_when_the_performer_is_missing() {
    let others = [text("TPE2", "Album artist"), text("TCOM", "Composer"), text("TXXX", "aART\0Someone")];
    assert_eq!(names(&tagged(4, &others, TONE)), pair("", ""));
    let (title, artist, album, composer) = ((b"\xa9nam", 1, &b"Song"[..]), (b"\xa9ART", 1, &b"Artist"[..]), (b"aART", 1, &b"Album artist"[..]), (b"\xa9wrt", 1, &b"Composer"[..]));
    assert_eq!(names(&movie(&[title, composer, album, artist])), pair("Song", "Artist"));
    assert_eq!(names(&movie(&[title, album, composer])), pair("Song", "Album artist"));
    assert_eq!(names(&movie(&[composer, album])), pair("", "Composer"));
    assert_eq!(song(&movie(&[])), Some((4., "".into(), "".into())));
}

#[test]
fn reads_vorbis_comments_in_any_case() {
    let file = flac(&["title=Song", "Artist=Alex Ray", "ALBUMARTIST=Someone"], b"cover");
    assert_eq!(song(&file), Some((2., "Song".into(), "Alex Ray".into())));
    assert_eq!(cover(&file).unwrap(), b"cover");
}

#[test]
fn takes_the_first_cover_that_is_not_empty() {
    assert_eq!(cover(&tagged(4, &[picture(3, b""), picture(4, b"back"), picture(3, b"front")], TONE)).unwrap(), b"back");
    assert_eq!(cover(&movie(&[(b"covr", 13, b"jpeg")])).unwrap(), b"jpeg");
    assert_eq!(cover(&tagged(4, &[text("TIT2", "Song"), picture(3, b"")], TONE)), None);
    assert_eq!(cover(TONE), None);
}

#[test]
fn asks_for_the_parts_it_needs() {
    let art: Vec<u8> = (0..600_000u32).map(|index| (index * 7 >> 3) as u8).collect();
    let padding = vec![0; 3 << 20];
    let file = [&tagged(4, &[picture(3, &art), text("TIT2", "Song")], TONE), &padding, &old_tag("", "Performer")[..]].concat();
    let end = (file.len() - 1) / BLOCK * BLOCK;
    let (reply, asked) = ask(2, &file);
    assert_eq!(asked, [0, end, BLOCK, 2 * BLOCK]);
    assert!(reply.unwrap().ends_with(&art));
    assert_eq!(names(&file), pair("Song", "Performer"));
    let whole: Vec<_> = (0..file.len()).step_by(BLOCK).map(|at| (at, &file[at..file.len().min(at + BLOCK)])).collect();
    assert_eq!(inspect(&request(1, file.len() as u64, &whole)).map(|reply| reply[1..].to_vec()), ask(1, &file).0);
}

#[test]
fn asks_for_a_missing_part_before_it_answers() {
    let info_frame_end = 227;
    let frames = TONE[info_frame_end..].repeat(150);
    let whole = song(&tagged(4, &[text("TIT2", "Song")], &frames)).unwrap();
    assert!((whole.0 - 157.).abs() < 1., "{}", whole.0);
    for before in [0, 2, 300, 1500] {
        let file = tagged(4, &[text("TIT2", "Song"), text("TXXX", &"x".repeat(BLOCK - before - 36))], &frames);
        assert_eq!(file.len(), BLOCK - before + frames.len());
        assert_eq!(ask(1, &file).1, [0, 3 * BLOCK, BLOCK]);
        assert_eq!(song(&file), Some(whole.clone()), "{before} bytes before the next part");
    }
}

#[test]
fn cuts_long_texts_between_characters() {
    let long = "x".repeat(1023);
    assert_eq!(names(&tagged(4, &[text("TIT2", &format!("{long}Я")), text("TPE1", &format!("{long}yz"))], TONE)), (long.clone(), format!("{long}y")));
}

#[test]
fn ignores_impossible_lengths() {
    assert_eq!(song(&wav(1, 8, 8000)).unwrap().0, f64::from(0xf000_0000u32) / 8000.);
    assert_eq!(song(&wav(1, 8, 4000)).unwrap().0, 0.);
}

#[test]
fn a_crash_of_the_library_gives_no_answer() {
    assert!(song(&wav(2, 16, 8000)).is_some());
    assert_eq!(song(&wav(0xffff, 16, 8000)), None);
}

#[test]
fn refuses_movies_that_did_not_pass_the_check() {
    let sizes = MOVIE.windows(4).position(|name| name == b"stsz").unwrap() + 8;
    let with = |count: usize| [&MOVIE[..sizes], &1u32.to_be_bytes(), &(count as u32).to_be_bytes(), &MOVIE[sizes + 8..]].concat();
    assert!(song(&with(1000)).is_some());
    assert_eq!(song(&with(MOVIE.len() + 1)), None);
    assert_eq!(song(&[&[0; 512], MOVIE].concat()), None);
    assert!(song(MOVIE).is_some());
}

#[test]
fn refuses_what_is_not_a_song_or_not_a_request() {
    assert_eq!(song(b"no song"), None);
    assert_eq!(song(include_bytes!("media/tone.jpg")), None);
    let file = tagged(4, &[picture(3, b"cover")], TONE);
    let about = |question: u8| request(question, file.len() as u64, &[(0, &file)]);
    let good = about(1);
    assert!(inspect(&good).is_some() && inspect(&about(2)).is_some());
    let block = [0; BLOCK];
    let bad = [
        vec![],
        good[..good.len() - 1].to_vec(),
        [&good[..], &[0]].concat(),
        about(0),
        about(5),
        request(1, 0, &[]),
        request(1, (4 << 30) + 1, &[(0, &block)]),
        request(1, TONE.len() as u64 + 1, &[(0, TONE)]),
        request(1, TONE.len() as u64 - 1, &[(0, TONE)]),
        request(1, 2 * BLOCK as u64, &[(1, &block)]),
        request(1, 2 * BLOCK as u64, &[(0, &[])]),
    ];
    for (index, body) in bad.iter().enumerate() {
        assert_eq!(inspect(body), None, "request {index}");
    }
}

#[test]
fn damaged_songs_give_a_valid_answer_or_none() {
    let songs = [
        tagged(4, &[text("TIT2", "Song"), text("TPE1", "First\0Second"), picture(3, b"cover")], &[TONE, &old_tag("Old", "Older")].concat()),
        movie(&[(b"\xa9nam", 1, b"Song"), (b"aART", 1, b"Artist"), (b"covr", 13, b"jpeg")]),
        flac(&["TITLE=Song", "ARTIST=Artist"], b"cover"),
        include_bytes!("media/voice.ogg").to_vec(),
    ];
    let mut state = 1u64;
    let mut random = |limit: usize| {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (state >> 33) as usize % limit
    };
    for round in 0..4000 {
        let mut file = songs[round % songs.len()].clone();
        for _ in 0..1 + random(4) {
            let near = [200, 6000, file.len()][random(3)].min(file.len());
            let at = if random(2) == 0 { random(near) } else { file.len() - 1 - random(near) };
            match random(3) {
                0 => file[at] = random(256) as u8,
                1 => file[at..].iter_mut().take(4).for_each(|byte| *byte = 0xff),
                _ => file.truncate(at.max(1)),
            }
        }
        if let Some((length, title, performer)) = song(&file) {
            assert!((0. ..=604_800.).contains(&length) && title.len() <= 1024 && performer.len() <= 1024, "round {round}");
        }
        assert_ne!(cover(&file), Some(Vec::new()), "round {round}");
    }
}
