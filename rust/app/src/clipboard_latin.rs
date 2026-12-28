use loom_bridge::{LoomBridgeAnswer, bytes};

pub fn decode(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| (id == 0).then(|| telegram_clipboard_format::text(input, "STRING")).flatten().map(String::into_bytes))
}
