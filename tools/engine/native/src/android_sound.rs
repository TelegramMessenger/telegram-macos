use safer_ffi::{prelude::*, slice};

const UNAVAILABLE: i32 = 2;
const GONE: i32 = 2;

type Changed = extern "C" fn(u32);

#[ffi_export]
pub fn client_output_served() -> bool {
    false
}

#[ffi_export]
pub fn client_output_open(_id: u32, _rate: u32, _channels: u32, _wants: Changed) -> i32 {
    UNAVAILABLE
}

#[ffi_export]
pub fn client_output_need(_id: u32) -> usize {
    0
}

#[ffi_export]
pub fn client_output_put(_id: u32, _samples: slice::Ref<'_, u8>) -> isize {
    -1
}

#[ffi_export]
pub fn client_output_run(_id: u32, _running: bool) {}

#[ffi_export]
pub fn client_output_flush(_id: u32) {}

#[ffi_export]
pub fn client_output_gain(_id: u32, _gain: f32) {}

#[ffi_export]
pub fn client_output_speed(_id: u32, _speed: f64) {}

#[ffi_export]
pub fn client_output_state(_id: u32) -> i32 {
    GONE
}

#[ffi_export]
pub fn client_output_played(_id: u32) -> f64 {
    0.
}

#[ffi_export]
pub fn client_output_close(_id: u32) {}

#[ffi_export]
pub fn client_output_watch(_id: u32, _changed: Changed) -> i32 {
    UNAVAILABLE
}

#[ffi_export]
pub fn client_output_unwatch(_id: u32) {}

#[ffi_export]
pub fn client_output_devices(_names: slice::Mut<'_, u8>) -> isize {
    -1
}

#[ffi_export]
pub fn client_call_sound_served() -> bool {
    false
}

#[ffi_export]
pub fn client_call_sound_open(_id: u32) -> i32 {
    UNAVAILABLE
}

#[ffi_export]
pub fn client_call_sound_read(_id: u32, _samples: slice::Mut<'_, f32>, _wait_ms: u32) -> isize {
    -1
}

#[ffi_export]
pub fn client_call_sound_close(_id: u32) {}

#[ffi_export]
pub fn client_microphone_open(_id: u32, _number: i32, _changed: Changed) -> i32 {
    UNAVAILABLE
}

#[ffi_export]
pub fn client_microphone_read(_id: u32, _samples: slice::Mut<'_, u8>) -> isize {
    -1
}

#[ffi_export]
pub fn client_microphone_close(_id: u32) {}
