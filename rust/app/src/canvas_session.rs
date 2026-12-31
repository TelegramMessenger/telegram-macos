use loom_bridge::{LoomBridgeAnswer, border, find, keep};
use std::sync::Mutex;
use telegram_canvas_editing::{Session, wire};

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_: &Mutex<Session>| 0, || wire::open(input).map(Mutex::new))
}

fn step(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<Mutex<Session>>(id) else { return false };
    let Ok(mut session) = kept.lock() else { return false };
    wire::step(&mut session, input, output)
}

fn list(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let Some(kept) = find::<Mutex<Session>>(id) else { return false };
    let Ok(session) = kept.lock() else { return false };
    wire::list(&session, output)
}

fn hit(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    wire::hit(input, output)
}

border! {
    answer telegram_canvas_session_open = open;
}

border! {
    fill telegram_canvas_session_step = step;
    fill telegram_canvas_session_list = list;
    fill telegram_canvas_session_hit = hit;
}
