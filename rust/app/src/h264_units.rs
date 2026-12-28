use loom_bridge::{LoomBridgeAnswer, bytes};

fn h264_configuration(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| (id == 0).then(|| telegram_h264_units::decoder_configuration(input)).flatten())
}

fn h264_sample(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| (id == 0).then(|| telegram_h264_units::sample(input)))
}

loom_bridge::border! {
    answer telegram_h264_configuration = h264_configuration;
    answer telegram_h264_sample = h264_sample;
}
