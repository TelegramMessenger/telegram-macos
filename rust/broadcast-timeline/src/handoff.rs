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
pub struct Handoff {
    pub mode: Mode,
    pub is_kept: bool,
    pub is_broadcast_connected: bool,
    pub is_rtc_connected: bool,
    pub is_stopped: bool,
    pub is_playing: bool,
}

impl Handoff {
    pub fn set_mode(&mut self, mode: Mode, keep_broadcast_if_was_enabled: bool) -> bool {
        if self.is_stopped || (self.mode == mode && mode != Mode::None) {
            return false;
        }
        let previous = std::mem::replace(&mut self.mode, mode);
        if previous == Mode::Broadcast {
            if keep_broadcast_if_was_enabled {
                self.is_kept = true;
            } else {
                self.is_playing = false;
            }
        }
        if mode == Mode::Broadcast {
            self.is_broadcast_connected = false;
            self.is_playing = true;
        }
        true
    }

    pub fn set_rtc_connected(&mut self, is_connected: bool) -> bool {
        if self.is_stopped || self.is_rtc_connected == is_connected {
            return false;
        }
        self.is_rtc_connected = is_connected;
        if self.is_kept {
            self.is_kept = false;
            self.is_playing = false;
        }
        true
    }

    #[must_use]
    pub fn is_tick_due(&self) -> bool {
        !self.is_stopped && !self.is_broadcast_connected && (self.mode == Mode::Broadcast || self.is_kept)
    }

    pub fn tick(&mut self) -> bool {
        if !self.is_tick_due() {
            return false;
        }
        self.is_broadcast_connected = true;
        true
    }

    pub fn stop(&mut self) -> bool {
        self.is_stopped = true;
        self.is_kept = false;
        self.is_playing = false;
        false
    }

    #[must_use]
    pub fn network(&self) -> NetworkState {
        let is_transitioning = self.is_kept && self.is_broadcast_connected;
        match self.mode {
            Mode::Broadcast => NetworkState {
                is_connected: self.is_broadcast_connected,
                is_transitioning_from_broadcast_to_rtc: false,
                mode: self.mode,
            },
            _ => NetworkState {
                is_connected: (self.mode == Mode::Rtc && self.is_rtc_connected) || is_transitioning,
                is_transitioning_from_broadcast_to_rtc: is_transitioning,
                mode: self.mode,
            },
        }
    }
}
