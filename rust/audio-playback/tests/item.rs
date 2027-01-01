use telegram_audio_playback::item::{
    SongMetadataInput, TextChoice, file_extension, item_audio_state, item_seek_progress,
    music_titles, queues_file, song_metadata,
};
use telegram_audio_playback::playback::{DisplayState, PlaybackStatus, PlayerStatus};

fn status(generation: f64, timestamp: f64, duration: f64, rate: f64, kind: PlaybackStatus) -> PlayerStatus {
    PlayerStatus {
        generation_timestamp: generation,
        duration,
        width: 0.0,
        height: 0.0,
        timestamp,
        base_rate: rate,
        volume: 1.0,
        seek_id: 0,
        status: kind,
        is_failed: false,
    }
}

#[test]
fn song_extension_and_title_fallbacks() {
    for (mime, name, expected) in [
        ("audio/x-m4a", Some("song.mp3"), "m4a"),
        ("audio/mp4", Some("song.ogg"), "mp4"),
        ("audio/m4a-mp4", None, "m4a"),
        ("audio/mpeg", Some("song.flac"), "flac"),
        ("audio/mpeg", Some("song"), ""),
        ("audio/mpeg", None, "mp3"),
        ("audio/mpeg", Some("dir//sub/song.ogg//"), "ogg"),
        ("audio/mpeg", Some(".hidden"), ""),
        ("audio/mpeg", Some(".hidden.wav"), "wav"),
        ("audio/mpeg", Some("song."), ""),
        ("audio/mpeg", Some(".."), ""),
        ("audio/mpeg", Some("///"), ""),
    ] {
        assert_eq!(file_extension(mime, name, false), expected, "{mime} {name:?}");
    }
    assert_eq!(file_extension("audio/mpeg", Some("dir\\sub\\track.opus\\"), true), "opus");

    assert_eq!(
        music_titles(true, Some("Song"), Some("Band"), None),
        (TextChoice::Literal("Song".to_owned()), TextChoice::Literal("Band".to_owned()))
    );
    assert_eq!(
        music_titles(true, None, Some("Band"), None),
        (TextChoice::Untitled, TextChoice::Literal("Band".to_owned()))
    );
    assert_eq!(
        music_titles(true, Some("Song"), None, Some("track.mp3")),
        (TextChoice::Literal("Song".to_owned()), TextChoice::Literal("track.mp3".to_owned()))
    );
    assert_eq!(
        music_titles(true, None, None, None),
        (TextChoice::Literal(String::new()), TextChoice::UnknownArtist)
    );
    assert_eq!(
        music_titles(false, None, None, None),
        (TextChoice::Literal(String::new()), TextChoice::UnknownArtist)
    );
}

#[test]
fn song_metadata_handles_single_voice_video_and_music() {
    let single = song_metadata(&SongMetadataInput {
        entry_kind: 0,
        mime_type: "audio/mp4",
        file_name: Some("ignored.ogg"),
        has_audio: false,
        title: Some("Track"),
        performer: None,
        forward_author: None,
        author: None,
        windows_slashes: false,
    });
    assert_eq!(single.ext, "mp4");
    assert_eq!(single.song, TextChoice::Literal("Track".to_owned()));
    assert_eq!(single.performer, TextChoice::Literal(String::new()));

    let voice = song_metadata(&SongMetadataInput {
        entry_kind: 1,
        mime_type: "audio/ogg",
        file_name: Some("v.ogg"),
        has_audio: true,
        title: None,
        performer: None,
        forward_author: Some("Alice"),
        author: Some("Bob"),
        windows_slashes: false,
    });
    assert_eq!(voice.ext, "ogg");
    assert_eq!(voice.song, TextChoice::Literal("Alice".to_owned()));
    assert_eq!(voice.performer, TextChoice::VoiceMessage);

    let video = song_metadata(&SongMetadataInput {
        entry_kind: 2,
        mime_type: "video/mp4",
        file_name: None,
        has_audio: false,
        title: None,
        performer: None,
        forward_author: None,
        author: Some("You"),
        windows_slashes: false,
    });
    assert_eq!(video.ext, "mp4");
    assert_eq!(video.song, TextChoice::Literal("You".to_owned()));
    assert_eq!(video.performer, TextChoice::VideoMessage);
}

#[test]
fn chat_queues_keep_music_and_voice_messages_apart() {
    let cases = [(false, false, true), (true, false, false), (false, true, false)];
    assert_eq!(
        cases.map(|(v, r, m)| queues_file(false, v, r, m)),
        [true, false, false]
    );
    assert_eq!(
        cases.map(|(v, r, m)| queues_file(true, v, r, m)),
        [false, true, true]
    );
}

#[test]
fn item_audio_state_and_seek_progress() {
    let playing = status(100.0, 10.0, 100.0, 2.0, PlaybackStatus::Playing);
    assert_eq!(
        item_audio_state(playing, Some(105.0)),
        DisplayState::Playing { current: 20.0, duration: 100.0, progress: 0.2 }
    );
    assert_eq!(
        item_audio_state(playing, Some(600.0)),
        DisplayState::Playing { current: 100.0, duration: 100.0, progress: 1.0 }
    );
    let zero_gen = status(0.0, 10.0, 100.0, 2.0, PlaybackStatus::Playing);
    assert_eq!(
        item_audio_state(zero_gen, Some(105.0)),
        DisplayState::Playing { current: 10.0, duration: 100.0, progress: 0.1 }
    );

    let sought = item_seek_progress(playing, 0.5).unwrap();
    assert_eq!(sought.timestamp, 50.0);
    assert_eq!(
        sought.display,
        Some(DisplayState::Playing { current: 50.0, duration: 100.0, progress: 0.5 })
    );
    let clamped = item_seek_progress(playing, 5.0).unwrap();
    assert_eq!(clamped.timestamp, 100.0);
    assert!(item_seek_progress(playing, f64::NAN).is_none());

    let buffering = status(100.0, 10.0, 100.0, 1.0, PlaybackStatus::Buffering { initial: true, while_playing: true });
    let buf_seek = item_seek_progress(buffering, 0.25).unwrap();
    assert_eq!(buf_seek.timestamp, 25.0);
    assert!(buf_seek.display.is_none());
}
