use crate::item::{
    SongMetadataInput, TextChoice, item_audio_state, item_seek_progress, queues_file, song_metadata,
};
use crate::playback::{
    DisplayState, Effect, Event, Kind, OrderState, Playback, PlaybackStatus, PlayerStatus,
    StepResult, Track,
};

pub const OP_OPEN_PLAYBACK: u8 = 0;
pub const OP_STEP_PLAYBACK: u8 = 1;
pub const OP_ITEM_STATE: u8 = 2;
pub const OP_SONG_META: u8 = 3;

pub struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        Self(bytes)
    }

    pub fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (head, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(head)
    }

    pub fn u8(&mut self) -> Option<u8> {
        Some(self.take(1)?[0])
    }

    pub fn bool(&mut self) -> Option<bool> {
        match self.u8()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    pub fn u32(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?))
    }

    pub fn u64(&mut self) -> Option<u64> {
        Some(u64::from_le_bytes(self.take(8)?.try_into().ok()?))
    }

    pub fn i64(&mut self) -> Option<i64> {
        Some(i64::from_le_bytes(self.take(8)?.try_into().ok()?))
    }

    pub fn f32(&mut self) -> Option<f32> {
        Some(f32::from_bits(self.u32()?))
    }

    pub fn f64(&mut self) -> Option<f64> {
        Some(f64::from_bits(self.u64()?))
    }

    pub fn finish(&self) -> Option<()> {
        self.0.is_empty().then_some(())
    }

    pub fn string(&mut self) -> Option<&'a str> {
        let len = usize::try_from(self.u32()?).ok()?;
        let bytes = self.take(len)?;
        std::str::from_utf8(bytes).ok()
    }

    pub fn opt_string(&mut self, present: bool) -> Option<Option<&'a str>> {
        if present { Some(Some(self.string()?)) } else { Some(None) }
    }

    pub fn player_status(&mut self) -> Option<PlayerStatus> {
        Some(PlayerStatus {
            generation_timestamp: self.f64()?,
            duration: self.f64()?,
            width: self.f64()?,
            height: self.f64()?,
            timestamp: self.f64()?,
            base_rate: self.f64()?,
            volume: self.f32()?,
            seek_id: self.i64()?,
            status: PlaybackStatus::from_u8(self.u8()?)?,
            is_failed: self.bool()?,
        })
    }
}

pub fn put_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub fn put_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub fn put_f32(out: &mut Vec<u8>, value: f32) {
    put_u32(out, value.to_bits());
}

pub fn put_f64(out: &mut Vec<u8>, value: f64) {
    put_u64(out, value.to_bits());
}

pub fn put_str(out: &mut Vec<u8>, value: &str) {
    put_u32(out, value.len() as u32);
    out.extend_from_slice(value.as_bytes());
}

pub fn put_text_choice(out: &mut Vec<u8>, choice: &TextChoice) {
    match choice {
        TextChoice::Literal(text) => {
            out.push(0);
            put_str(out, text);
        }
        TextChoice::Untitled => out.push(1),
        TextChoice::UnknownArtist => out.push(2),
        TextChoice::VoiceMessage => out.push(3),
        TextChoice::VideoMessage => out.push(4),
    }
}

pub fn put_display_state(out: &mut Vec<u8>, state: DisplayState) {
    match state {
        DisplayState::Waiting => out.push(0),
        DisplayState::Playing { current, duration, progress } => {
            out.push(1);
            put_f64(out, current);
            put_f64(out, duration);
            put_f64(out, progress);
        }
        DisplayState::Paused { current, duration, progress } => {
            out.push(2);
            put_f64(out, current);
            put_f64(out, duration);
            put_f64(out, progress);
        }
        DisplayState::Stopped => out.push(3),
        DisplayState::Fetching(progress) => {
            out.push(4);
            put_f32(out, progress);
        }
    }
}

pub fn handle_item_state(input: &[u8]) -> Option<Vec<u8>> {
    let mut reader = Reader::new(input);
    let mode = reader.u8()?;
    let status = reader.player_status()?;
    match mode {
        0 => {
            reader.finish()?;
            let mut out = Vec::with_capacity(25);
            put_display_state(&mut out, item_audio_state(status, None));
            Some(out)
        }
        1 => {
            let now = reader.f64()?;
            reader.finish()?;
            let mut out = Vec::with_capacity(25);
            put_display_state(&mut out, item_audio_state(status, Some(now)));
            Some(out)
        }
        2 => {
            let progress = reader.f64()?;
            reader.finish()?;
            let mut out = Vec::with_capacity(35);
            match item_seek_progress(status, progress) {
                None => out.push(0),
                Some(result) => {
                    out.push(1);
                    out.push(u8::from(result.display.is_some()));
                    put_f64(&mut out, result.timestamp);
                    if let Some(display) = result.display {
                        put_display_state(&mut out, display);
                    }
                }
            }
            Some(out)
        }
        _ => None,
    }
}

pub fn handle_song_meta(input: &[u8]) -> Option<Vec<u8>> {
    let mut reader = Reader::new(input);
    match reader.u8()? {
        0 => {
            let entry_kind = reader.u8()?;
            let flags = reader.u8()?;
            let mime = reader.string()?;
            let file_name = reader.opt_string(flags & 1 != 0)?;
            let title = reader.opt_string(flags & 4 != 0)?;
            let performer = reader.opt_string(flags & 8 != 0)?;
            let forward_author = reader.opt_string(flags & 16 != 0)?;
            let author = reader.opt_string(flags & 32 != 0)?;
            reader.finish()?;
            let meta = song_metadata(&SongMetadataInput {
                entry_kind,
                mime_type: mime,
                file_name,
                has_audio: flags & 2 != 0,
                title,
                performer,
                forward_author,
                author,
                windows_slashes: cfg!(windows),
            });
            let mut out = Vec::new();
            put_str(&mut out, &meta.ext);
            put_text_choice(&mut out, &meta.song);
            put_text_choice(&mut out, &meta.performer);
            Some(out)
        }
        1 => {
            let voice = reader.bool()?;
            let is_voice = reader.bool()?;
            let is_video = reader.bool()?;
            let is_music = reader.bool()?;
            reader.finish()?;
            Some(vec![u8::from(queues_file(voice, is_voice, is_video, is_music))])
        }
        _ => None,
    }
}

pub fn decode_open(input: &[u8]) -> Option<Playback> {
    let mut reader = Reader::new(input);
    let kind = Kind::from_u8(reader.u8()?)?;
    let rate = reader.f64()?;
    let volume = reader.f32()?;
    reader.finish()?;
    Some(Playback::new(kind, rate, volume))
}

pub fn step_playback(playback: &mut Playback, input: &[u8]) -> Option<Vec<u8>> {
    let mut reader = Reader::new(input);
    let raw_source = reader.u64()?;
    let source = (raw_source != 0).then_some(raw_source);
    let choice = usize::try_from(reader.u64()?).ok()?;
    let event = match reader.u8()? {
        0 => Event::Start,
        1 => Event::Cleanup,
        2 => {
            let flags = reader.u8()?;
            let preferred_raw = reader.u32()?;
            let count = usize::try_from(reader.u32()?).ok()?;
            let mut tracks = Vec::with_capacity(count.min(4096));
            for _ in 0..count {
                tracks.push(Track { id: reader.u64()?, resource: reader.u64()? });
            }
            Event::Playlist {
                tracks,
                preferred: (flags & 1 != 0).then_some(preferred_raw as usize),
                updated: flags & 2 != 0,
                selecting: flags & 4 != 0,
            }
        }
        3 => Event::Select(reader.u32()? as usize),
        4 => Event::Play,
        5 => Event::Pause,
        6 => Event::Step { forward: reader.bool()? },
        7 => Event::Ended,
        8 => Event::Stop,
        9 => Event::Complete,
        10 => Event::Closed,
        11 => {
            let token = reader.u64()?;
            let allowed = reader.bool()?;
            let has_initial = reader.bool()?;
            let initial = if has_initial { Some(reader.player_status()?) } else { None };
            Event::Authorized { token, allowed, initial }
        }
        12 => Event::Order(OrderState::from_u8(reader.u8()?)?),
        13 => Event::CycleRepeat { one_first: reader.bool()? },
        14 => Event::Rate(reader.f64()?),
        15 => Event::Volume(reader.f32()?),
        16 => Event::Status(reader.player_status()?),
        17 => Event::Seek(reader.f64()?),
        18 => Event::Fetching(reader.f32()?),
        19 => Event::Fetched,
        20 => Event::BeginPending,
        21 => Event::ResolvePendingFailed,
        22 => Event::SelectOrToggle {
            index: reader.u32()? as usize,
            has_song: reader.bool()?,
        },
        23 => Event::SeekProgress(reader.f32()?),
        24 => Event::PlayOrPause { has_song: reader.bool()? },
        _ => return None,
    };
    reader.finish()?;
    let result = playback.reduce(event, source, choice);
    Some(encode_step(playback, result))
}

fn encode_step(playback: &Playback, mut result: StepResult) -> Vec<u8> {
    let emit_ready = matches!(result.effects.last(), Some(Effect::Ready));
    if emit_ready {
        result.effects.pop();
    }
    let mut out = Vec::with_capacity(96);
    out.push(u8::from(result.accepted));
    out.push(playback.status() as u8);
    out.push(playback.repeat_state() as u8);
    out.push(playback.order_state() as u8);
    let flags = u8::from(playback.next_enabled())
        | (u8::from(playback.prev_enabled()) << 1)
        | (u8::from(playback.current().is_some()) << 2)
        | (u8::from(playback.position().is_some()) << 3)
        | (u8::from(result.cancel_pending) << 4)
        | (u8::from(emit_ready) << 5);
    out.push(flags);
    put_f32(&mut out, playback.volume());
    put_f64(&mut out, playback.base_rate());
    put_u64(&mut out, playback.session().unwrap_or(0));
    put_u64(&mut out, playback.subscription().unwrap_or(0));
    put_u32(&mut out, playback.current().unwrap_or(0) as u32);
    if let Some(position) = playback.position() {
        put_f64(&mut out, position.generation_timestamp);
        put_f64(&mut out, position.duration);
        put_f64(&mut out, position.timestamp);
    }
    put_u32(&mut out, result.effects.len() as u32);
    for effect in result.effects {
        match effect {
            Effect::Subscribe => out.push(0),
            Effect::Unsubscribe => out.push(1),
            Effect::Ready => out.push(2),
            Effect::Detach => out.push(3),
            Effect::Bind => out.push(4),
            Effect::Authorize(token) => {
                out.push(5);
                put_u64(&mut out, token);
            }
            Effect::Open => out.push(6),
            Effect::Resume => out.push(7),
            Effect::Pause => out.push(8),
            Effect::Rate => out.push(9),
            Effect::Volume => out.push(10),
            Effect::Observe => out.push(11),
            Effect::Mark => out.push(12),
            Effect::Notify(notice) => {
                out.push(13);
                out.push(notice as u8);
            }
            Effect::Close => out.push(14),
            Effect::Finish => out.push(15),
            Effect::Advance(index) => {
                out.push(16);
                put_u32(&mut out, index as u32);
            }
            Effect::Display(state) => {
                out.push(17);
                put_display_state(&mut out, state);
            }
            Effect::Timer(moves) => {
                out.push(18);
                out.push(u8::from(moves));
            }
            Effect::Seek(seconds) => {
                out.push(19);
                put_f64(&mut out, seconds);
            }
            Effect::Prefetch(indices) => {
                out.push(20);
                put_u32(&mut out, indices.len() as u32);
                for index in indices {
                    put_u32(&mut out, index as u32);
                }
            }
        }
    }
    out
}
