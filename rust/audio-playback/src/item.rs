use crate::playback::{DisplayState, PlaybackStatus, PlayerStatus, swift_max, swift_min};

pub fn file_extension(mime_type: &str, file_name: Option<&str>, windows_slashes: bool) -> String {
    if mime_type.contains("m4a") {
        return "m4a".to_owned();
    }
    if mime_type.contains("mp4") {
        return "mp4".to_owned();
    }
    let Some(name) = file_name else {
        return "mp3".to_owned();
    };
    path_extension(name, windows_slashes).to_owned()
}

fn is_separator(ch: char, windows_slashes: bool) -> bool {
    ch == '/' || (windows_slashes && ch == '\\')
}

pub fn path_extension(path: &str, windows_slashes: bool) -> &str {
    let trimmed = path.trim_end_matches(|ch| is_separator(ch, windows_slashes));
    let component = match trimmed.rfind(|ch| is_separator(ch, windows_slashes)) {
        Some(pos) => &trimmed[pos + 1..],
        None => trimmed,
    };
    let Some(dot) = component.rfind('.') else {
        return "";
    };
    if dot == 0 {
        return "";
    }
    &component[dot + 1..]
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum TextChoice {
    Literal(String),
    Untitled,
    UnknownArtist,
    VoiceMessage,
    VideoMessage,
}

pub struct SongMetadataInput<'a> {
    pub entry_kind: u8,
    pub mime_type: &'a str,
    pub file_name: Option<&'a str>,
    pub has_audio: bool,
    pub title: Option<&'a str>,
    pub performer: Option<&'a str>,
    pub forward_author: Option<&'a str>,
    pub author: Option<&'a str>,
    pub windows_slashes: bool,
}

pub struct SongMetadata {
    pub ext: String,
    pub song: TextChoice,
    pub performer: TextChoice,
}

pub fn music_titles(
    has_audio: bool,
    title: Option<&str>,
    performer: Option<&str>,
    file_name: Option<&str>,
) -> (TextChoice, TextChoice) {
    if has_audio {
        let song = match title {
            Some(value) => TextChoice::Literal(value.to_owned()),
            None => {
                if performer.is_none() {
                    TextChoice::Literal(String::new())
                } else {
                    TextChoice::Untitled
                }
            }
        };
        let artist = match performer.or(file_name) {
            Some(value) => TextChoice::Literal(value.to_owned()),
            None => TextChoice::UnknownArtist,
        };
        (song, artist)
    } else {
        let artist = match file_name {
            Some(value) => TextChoice::Literal(value.to_owned()),
            None => TextChoice::UnknownArtist,
        };
        (TextChoice::Literal(String::new()), artist)
    }
}

pub fn song_metadata(input: &SongMetadataInput<'_>) -> SongMetadata {
    match input.entry_kind {
        0 => SongMetadata {
            ext: file_extension(input.mime_type, None, input.windows_slashes),
            song: TextChoice::Literal(input.title.unwrap_or("").to_owned()),
            performer: TextChoice::Literal(input.performer.unwrap_or("").to_owned()),
        },
        1 | 2 => SongMetadata {
            ext: file_extension(input.mime_type, input.file_name, input.windows_slashes),
            song: TextChoice::Literal(input.forward_author.or(input.author).unwrap_or("").to_owned()),
            performer: if input.entry_kind == 1 {
                TextChoice::VoiceMessage
            } else {
                TextChoice::VideoMessage
            },
        },
        _ => {
            let (song, performer) =
                music_titles(input.has_audio, input.title, input.performer, input.file_name);
            SongMetadata {
                ext: file_extension(input.mime_type, input.file_name, input.windows_slashes),
                song,
                performer,
            }
        }
    }
}

pub fn queues_file(voice: bool, is_voice: bool, is_instant_video: bool, is_music_file: bool) -> bool {
    if voice {
        is_voice || is_instant_video
    } else {
        is_music_file
    }
}

pub struct ItemSeekResult {
    pub timestamp: f64,
    pub display: Option<DisplayState>,
}

pub fn item_seek_progress(status: PlayerStatus, progress: f64) -> Option<ItemSeekResult> {
    if !progress.is_finite() || !status.duration.is_finite() || status.duration <= 0.0 {
        return None;
    }
    let clamped = swift_min(1.0, swift_max(0.0, progress));
    let sought = status.after_seek(clamped);
    let display = if matches!(sought.status, PlaybackStatus::Buffering { .. }) {
        None
    } else {
        Some(sought.audio_state())
    };
    Some(ItemSeekResult { timestamp: sought.timestamp, display })
}

pub fn item_audio_state(status: PlayerStatus, now: Option<f64>) -> DisplayState {
    match now {
        Some(time) => status.advanced(time).audio_state(),
        None => status.audio_state(),
    }
}
