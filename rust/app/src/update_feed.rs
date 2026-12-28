use loom_bridge::{LoomBridgeAnswer, bytes};

loom_bridge::border! {
    answer telegram_update_feed_read = read;
}

fn read(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| telegram_update_feed::encode_feed(input).ok())
}
