#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Mode {
    #[default]
    None,
    Rtc,
    Broadcast,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct NetworkState {
    pub is_connected: bool,
    pub is_transitioning_from_broadcast_to_rtc: bool,
    pub mode: Mode,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Changes {
    pub playing: Option<bool>,
    pub state: Option<NetworkState>,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Handoff {
    mode: Mode,
    is_kept: bool,
    is_broadcast_connected: bool,
    is_rtc_connected: bool,
    is_stopped: bool,
    state: NetworkState,
    is_playing: bool,
}

impl Handoff {
    pub const STATUS_TICK_SECONDS: f64 = 0.5;

    pub fn new() -> Self {
        Self::default()
    }

    pub fn network_state(&self) -> NetworkState {
        self.state
    }

    pub fn is_broadcast_playing(&self) -> bool {
        self.is_playing
    }

    pub fn set_mode(&mut self, mode: Mode, keep_broadcast_if_was_enabled: bool) -> Changes {
        let mut changes = Changes::default();
        if self.is_stopped || (self.mode == mode && mode != Mode::None) {
            return changes;
        }
        let previous = std::mem::replace(&mut self.mode, mode);
        if previous == Mode::Broadcast {
            if keep_broadcast_if_was_enabled {
                self.is_kept = true;
            } else {
                self.set_playing(false, &mut changes);
            }
        }
        if mode == Mode::Broadcast {
            self.is_broadcast_connected = false;
            self.set_playing(true, &mut changes);
        }
        self.update(&mut changes);
        changes
    }

    pub fn set_rtc_connected(&mut self, is_connected: bool) -> Changes {
        let mut changes = Changes::default();
        if self.is_stopped || self.is_rtc_connected == is_connected {
            return changes;
        }
        self.is_rtc_connected = is_connected;
        if self.is_kept {
            self.is_kept = false;
            self.set_playing(false, &mut changes);
        }
        self.update(&mut changes);
        changes
    }

    pub fn tick(&mut self) -> Changes {
        let mut changes = Changes::default();
        let is_due = !self.is_broadcast_connected && (self.mode == Mode::Broadcast || self.is_kept);
        if !self.is_stopped && is_due {
            self.is_broadcast_connected = true;
            self.update(&mut changes);
        }
        changes
    }

    pub fn stop(&mut self) -> Changes {
        let mut changes = Changes::default();
        if !self.is_stopped {
            self.is_stopped = true;
            self.is_kept = false;
            self.set_playing(false, &mut changes);
        }
        changes
    }

    fn set_playing(&mut self, is_playing: bool, changes: &mut Changes) {
        if self.is_playing != is_playing {
            self.is_playing = is_playing;
            changes.playing = Some(is_playing);
        }
    }

    fn update(&mut self, changes: &mut Changes) {
        let transitioning = self.is_kept && self.is_broadcast_connected;
        let (is_connected, is_transitioning) = match self.mode {
            Mode::None => (transitioning, transitioning),
            Mode::Rtc => (self.is_rtc_connected || transitioning, transitioning),
            Mode::Broadcast => (self.is_broadcast_connected, false),
        };
        let state =
            NetworkState { is_connected, is_transitioning_from_broadcast_to_rtc: is_transitioning, mode: self.mode };
        if state != self.state {
            self.state = state;
            changes.state = Some(state);
        }
    }
}
