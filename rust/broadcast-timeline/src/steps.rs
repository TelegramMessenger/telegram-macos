use crate::{
    Mode, NetworkState,
    player::{Event as Told, Order as Asked},
};

pub(crate) const GO_ON: Told = Told::Continue { quality: None };

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    Open,
    Mode { mode: Mode, keeps: bool },
    Rtc { is_connected: bool },
    Joined,
    Playback { seconds: f64, is_playing: bool },
    Read { id: u64, is_film: bool, sound: Option<f64> },
    Stop,
    Player { play: u32, event: Told },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Order {
    Rest,
    Keep,
    Playing { is_playing: bool },
    State(NetworkState),
    Clear,
    Read { id: u64 },
    Film { id: u64, start_ms: i64, end_ms: i64, sound: f64 },
    Show,
    Free { id: u64 },
    Player { play: u32, order: Asked },
}
