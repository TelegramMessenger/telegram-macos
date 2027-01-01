use crate::playback::{
    DisplayState, Effect, Event, Kind, OrderState, Playback, PlaybackStatus, PlayerStatus,
    StepResult, Track,
};

pub const OP_OPEN_PLAYBACK: u8 = 0;
pub const OP_STEP_PLAYBACK: u8 = 1;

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

pub fn put_i64(out: &mut Vec<u8>, value: i64) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub fn put_f32(out: &mut Vec<u8>, value: f32) {
    put_u32(out, value.to_bits());
}

pub fn put_f64(out: &mut Vec<u8>, value: f64) {
    put_u64(out, value.to_bits());
}

pub fn put_player_status(out: &mut Vec<u8>, status: PlayerStatus) {
    put_f64(out, status.generation_timestamp);
    put_f64(out, status.duration);
    put_f64(out, status.width);
    put_f64(out, status.height);
    put_f64(out, status.timestamp);
    put_f64(out, status.base_rate);
    put_f32(out, status.volume);
    put_i64(out, status.seek_id);
    out.push(status.status.to_u8());
    out.push(u8::from(status.is_failed));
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
    let mut out = Vec::with_capacity(128);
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
        put_player_status(&mut out, position);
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
                match state {
                    DisplayState::Waiting => out.push(0),
                    DisplayState::Playing { current, duration, progress } => {
                        out.push(1);
                        put_f64(&mut out, current);
                        put_f64(&mut out, duration);
                        put_f64(&mut out, progress);
                    }
                    DisplayState::Paused { current, duration, progress } => {
                        out.push(2);
                        put_f64(&mut out, current);
                        put_f64(&mut out, duration);
                        put_f64(&mut out, progress);
                    }
                    DisplayState::Stopped => out.push(3),
                    DisplayState::Fetching(progress) => {
                        out.push(4);
                        put_f32(&mut out, progress);
                    }
                }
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
