use loom_bridge::{LoomBridgeAnswer, bytes};

pub fn decode(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| (id == 0).then(|| telegram_clipboard_format::text(input, "STRING")).flatten().map(String::into_bytes))
}

pub fn decode_utf16(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| telegram_clipboard_format::text(input, match id {0 => "text/plain;charset=utf-16", 1 => "text/plain;charset=utf-16le", 2 => "text/plain;charset=utf-16be", _ => return None}).map(String::into_bytes))
}
