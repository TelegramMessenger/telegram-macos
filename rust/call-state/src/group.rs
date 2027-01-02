use crate::Engine;
use std::collections::BTreeMap;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Phase {
    Requesting,
    Active { scheduled: bool },
    Established,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Post {
    Nothing,
    Established,
    ScheduledActive,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Transition {
    pub wants_join: bool,
    pub resets_connecting: bool,
    pub post: Post,
}

pub fn transition(previous: Phase, next: Phase) -> Transition {
    let changed = previous != next;
    Transition {
        wants_join: changed && next == Phase::Active { scheduled: false },
        resets_connecting: changed && next == Phase::Requesting,
        post: match (previous, next) {
            (Phase::Established, _) => Post::Nothing,
            (_, Phase::Established) => Post::Established,
            (_, Phase::Active { scheduled: true }) => Post::ScheduledActive,
            _ => Post::Nothing,
        },
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Mode {
    Rtc,
    Broadcast { external: bool },
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Join {
    Rtc,
    StreamPlayer,
    CallContext,
    Remove,
}

pub fn join(mode: Mode, has_stream_player: bool) -> Join {
    match (mode, has_stream_player) {
        (Mode::Rtc, false) => Join::Rtc,
        (Mode::Broadcast { external: true }, true) => Join::StreamPlayer,
        (Mode::Broadcast { external: false }, false) => Join::CallContext,
        _ => Join::Remove,
    }
}

pub fn check_call(connected: bool, connecting: Option<bool>) -> Engine {
    match (connecting == Some(!connected), connected) {
        (true, _) => Engine::Keep,
        (false, false) => Engine::Start,
        (false, true) => Engine::Stop,
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct Gate {
    pub holding: bool,
    pub settling: bool,
    pub settled: bool,
    pub cancelled: bool,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Request {
    pub wants_join: bool,
    pub has_stream_player: bool,
    pub is_stream: bool,
    pub is_conference: bool,
    pub has_engine: bool,
    pub waits_for_weights: bool,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Decision {
    Nothing,
    Join,
    Hold { start_settling: bool },
}

impl Gate {
    pub fn decide(&mut self, request: Request) -> Decision {
        let resumes = self.holding && self.settled;
        if self.cancelled || !(request.wants_join || resumes) {
            return Decision::Nothing;
        }
        let uses_stream_player = request.has_stream_player && request.is_stream && !request.is_conference;
        if uses_stream_player || request.has_engine || !request.waits_for_weights || self.settled {
            self.holding = false;
            return Decision::Join;
        }
        self.holding = true;
        let start_settling = !self.settling;
        self.settling = true;
        Decision::Hold { start_settling }
    }

    pub fn settle(&mut self) -> bool {
        self.settling = false;
        self.settled = true;
        self.holding && !self.cancelled
    }

    pub fn cancel(&mut self) {
        self.cancelled = true;
        self.holding = false;
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Setting {
    Other,
    Flag(bool),
    Number(f64),
}

impl Setting {
    pub fn is_on(self) -> bool {
        match self {
            Setting::Other => false,
            Setting::Flag(flag) => flag,
            Setting::Number(number) => number != 0.0,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Media {
    pub uses_reference_engine: bool,
    pub dred_loss_percent: u8,
    pub receives_dred: bool,
}

impl Media {
    pub fn needs_weights(self) -> bool {
        self.dred_loss_percent > 0 || self.receives_dred
    }
}

pub fn media(is_stream: bool, custom_engine: Setting, loss: Setting, receive_killswitch: Setting) -> Media {
    const FIXED_LOSS: u8 = 25;
    Media {
        uses_reference_engine: !is_stream && !custom_engine.is_on(),
        dred_loss_percent: match loss {
            Setting::Flag(false) => 0,
            Setting::Number(number) if number.is_finite() => number.clamp(0.0, 100.0) as u8,
            _ => FIXED_LOSS,
        },
        receives_dred: !receive_killswitch.is_on(),
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Scheduled {
    Join,
    UpdateSummary,
    Nothing,
}

pub fn scheduled_update(has_timestamp: bool, is_started: bool) -> Scheduled {
    match (is_started, has_timestamp) {
        (true, _) => Scheduled::Nothing,
        (false, true) => Scheduled::UpdateSummary,
        (false, false) => Scheduled::Join,
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Press {
    Speaking,
    Waiting,
    Toggle,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Mute {
    Held,
    Muted,
    Unmuted,
}

pub fn push_to_talk(
    press: Press,
    connected: bool,
    muted: bool,
    can_unmute: Option<bool>,
    active: bool,
) -> (Option<Mute>, bool) {
    match press {
        Press::Speaking if connected && muted && can_unmute == Some(true) => (Some(Mute::Held), true),
        Press::Speaking => (None, active),
        Press::Waiting => ((active && !muted).then_some(Mute::Muted), false),
        Press::Toggle => {
            let action = match can_unmute {
                Some(true) => Some(Mute::Unmuted),
                Some(false) => None,
                None => Some(Mute::Muted),
            };
            (action.filter(|_| connected), active)
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Level {
    pub peer: i64,
    pub source: u32,
    pub level: f32,
    pub has_voice: bool,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Speaker {
    pub peer: i64,
    pub source: u32,
    pub heard_at: i32,
}

pub fn speakers(previous: &[Speaker], levels: &[Level], now: i32) -> Vec<Speaker> {
    let mut heard = BTreeMap::new();
    for level in levels {
        let speaks = level.level > 0.1 && level.has_voice;
        let speaker = Speaker { peer: level.peer, source: level.source, heard_at: now };
        let entry = heard.entry(level.peer).or_insert(None);
        if speaks {
            *entry = Some(speaker);
        }
    }
    for speaker in previous {
        let stays = if heard.contains_key(&speaker.peer) { 2 } else { 3 };
        let entry = heard.entry(speaker.peer).or_insert(None);
        if entry.is_none() && i64::from(now) - i64::from(speaker.heard_at) < stays {
            *entry = Some(*speaker);
        }
    }
    heard.into_values().flatten().collect()
}

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct Chord {
    pub keys: Vec<u16>,
    pub buttons: Vec<i64>,
    pub modifiers: Vec<(u16, u64)>,
}

impl Chord {
    fn count(&self) -> usize {
        self.keys.len() + self.buttons.len() + self.modifiers.len()
    }

    fn is_held_in(&self, held: &Chord) -> bool {
        if self.count() == 0
            || !self.keys.iter().all(|key| held.keys.contains(key))
            || !self.buttons.iter().all(|button| held.buttons.contains(button))
        {
            return false;
        }
        let (mut recorded, mut pressed) = (0, 0);
        for &(code, flags) in &self.modifiers {
            let Some(&(_, held_flags)) = held.modifiers.iter().find(|modifier| modifier.0 == code) else {
                return false;
            };
            recorded |= flags;
            pressed |= held_flags;
        }
        recorded == pressed
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Input {
    Other,
    KeyDown(u16),
    KeyUp(u16),
    ButtonDown(i64),
    ButtonUp(i64),
    ModifierDown { code: u16, flags: u64 },
    ModifierUp { code: u16 },
    Interrupted,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Change {
    Nothing,
    Began,
    Ended,
    Cancelled,
}

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct Hold {
    pub held: Chord,
    pub active: bool,
}

impl Hold {
    pub fn apply(&mut self, input: Input, binding: Option<&Chord>, accepts_presses: bool) -> Change {
        let count = self.held.count();
        let held = &mut self.held;
        match input {
            Input::KeyUp(code) => held.keys.retain(|&key| key != code),
            Input::ButtonUp(button) => held.buttons.retain(|&other| other != button),
            Input::ModifierDown { code, .. } | Input::ModifierUp { code }
                if held.modifiers.iter().any(|modifier| modifier.0 == code) =>
            {
                held.modifiers.retain(|modifier| modifier.0 != code)
            }
            Input::Interrupted => {
                let active = std::mem::take(self).active;
                return if active { Change::Cancelled } else { Change::Nothing };
            }
            Input::KeyDown(code) if accepts_presses && !held.keys.contains(&code) => held.keys.push(code),
            Input::ButtonDown(button) if accepts_presses && !held.buttons.contains(&button) => {
                held.buttons.push(button)
            }
            Input::ModifierDown { code, flags } if accepts_presses => held.modifiers.push((code, flags)),
            _ => {}
        }
        let matches = binding.is_none_or(|binding| binding.is_held_in(held));
        if !self.active && held.count() > count && matches {
            self.active = true;
            return Change::Began;
        }
        if self.active && held.count() < count && (binding.is_none() || !matches) {
            self.active = false;
            return Change::Ended;
        }
        Change::Nothing
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct Sources {
    pub active: u8,
    pub shares_space: bool,
}

impl Sources {
    pub fn hold(&mut self, change: Change, source: u8) -> bool {
        let bit = 1u8 << (source & 7);
        match change {
            Change::Began => {
                let idle = self.active == 0;
                self.active |= bit;
                idle
            }
            Change::Ended | Change::Cancelled if self.active & bit != 0 => {
                self.active &= !bit;
                self.active == 0
            }
            _ => false,
        }
    }

    pub fn toggle(&mut self, change: Change, source: u8) -> bool {
        let bit = 1u8 << (source & 7);
        match change {
            Change::Began => {
                self.active |= bit;
                false
            }
            Change::Ended | Change::Cancelled if self.active & bit != 0 => {
                self.active &= !bit;
                if change == Change::Cancelled {
                    return false;
                }
                if self.shares_space {
                    self.active = 0;
                }
                true
            }
            _ => false,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Volume {
    Keep,
    Silence,
    Full,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Muted {
    pub can_unmute: bool,
    pub by_you: bool,
}

pub fn mute_participant(
    mute: bool,
    local: bool,
    manages: bool,
    self_admin: bool,
    peer_admin: bool,
) -> (Option<Muted>, Volume) {
    if mute {
        let by_you = !local && !manages && !self_admin;
        let muted = Muted { can_unmute: local || !manages || peer_admin, by_you };
        (Some(muted), if by_you { Volume::Silence } else { Volume::Keep })
    } else if local {
        (None, Volume::Keep)
    } else if manages || self_admin {
        (Some(Muted { can_unmute: true, by_you: false }), Volume::Keep)
    } else {
        (None, Volume::Full)
    }
}
